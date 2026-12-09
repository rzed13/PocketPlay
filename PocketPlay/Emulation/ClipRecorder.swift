// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Photos

/// What a recording is handed by the running game, on the emulation thread.
struct ClipTap {
    let video: (VideoFrame) -> Void
    let audio: (UnsafePointer<Int16>, Int) -> Void
}

/// Pause menu › Record Clip: the game's own picture (no skin), enlarged with
/// sharp pixels, and its sound, written as a video and saved to Photos.
/// Time follows the game, so paused time isn't in the clip.
final class ClipRecorder {
    enum RecorderError: LocalizedError {
        case noPicture
        var errorDescription: String? { "the game isn't showing anything yet" }
    }

    private let session: EmulatorSession
    private let title: String
    private let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let queue = DispatchQueue(label: "Clip recording")
    private let scale: Int
    private let width: Int, height: Int
    private let fps: Int32 = 60
    private var frameIndex: Int64 = 0
    private var audioSamples: Int64 = 0
    private let sampleRate = Int(AudioOutput.defaultSampleRate)
    private var audioFormat: CMAudioFormatDescription?
    private var started = false
    private var finished = false

    /// The enlargement for a screen: about 720 pixels tall, in whole steps.
    static func scale(forHeight height: Int) -> Int { max(1, min(4, 720 / max(height, 1))) }

    init(session: EmulatorSession, title: String) throws {
        self.session = session
        self.title = title
        let size = session.videoSize
        guard size.width > 0, size.height > 0 else { throw RecorderError.noPicture }
        scale = Self.scale(forHeight: Int(size.height))
        // H.264 wants even sizes.
        width = (Int(size.width) * scale + 1) & ~1
        height = (Int(size.height) * scale + 1) & ~1
        url = FileManager.default.temporaryDirectory.appendingPathComponent("PocketPlay clip \(UUID().uuidString).mov")
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
        ])
        audioInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)
        writer.add(audioInput)
        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &audioFormat)
        guard writer.startWriting() else { throw writer.error ?? RecorderError.noPicture }
        writer.startSession(atSourceTime: .zero)
        started = true
        session.recordingTap = ClipTap(video: { [weak self] frame in self?.add(frame) },
                                       audio: { [weak self] samples, count in self?.add(samples, count: count) })
    }

    // MARK: Picture

    private func add(_ frame: VideoFrame) {
        let time = CMTime(value: frameIndex, timescale: fps)
        frameIndex += 1
        queue.async { [self] in
            guard !finished, videoInput.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
            guard let out else { return }
            CVPixelBufferLockBaseAddress(out, [])
            Self.enlarge(frame, by: scale, into: out)
            CVPixelBufferUnlockBaseAddress(out, [])
            adaptor.append(out, withPresentationTime: time)
        }
    }

    /// Copies RGBX pixels into a BGRA buffer, each pixel a `scale` x `scale` block.
    static func enlarge(_ frame: VideoFrame, by scale: Int, into buffer: CVPixelBuffer) {
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let outWidth = CVPixelBufferGetWidth(buffer), outHeight = CVPixelBufferGetHeight(buffer)
        let source = frame.buffer.bytes.assumingMemoryBound(to: UInt32.self)
        for y in 0..<frame.height {
            let firstRow = y * scale
            guard firstRow < outHeight else { break }
            let row = (base + firstRow * rowBytes).assumingMemoryBound(to: UInt32.self)
            var x = 0
            for sx in 0..<frame.width {
                // R,G,B,X bytes (little-endian 0xXXBBGGRR) → B,G,R,A (0xAARRGGBB).
                let p = source[y * frame.width + sx]
                let bgra = 0xFF00_0000 | (p & 0x0000_FF00) | ((p & 0xFF) << 16) | ((p >> 16) & 0xFF)
                for _ in 0..<scale where x < outWidth {
                    row[x] = bgra
                    x += 1
                }
            }
            for copy in 1..<scale where firstRow + copy < outHeight {
                memcpy(base + (firstRow + copy) * rowBytes, row, outWidth * 4)
            }
        }
    }

    // MARK: Sound

    private func add(_ samples: UnsafePointer<Int16>, count: Int) {
        let data = Data(bytes: samples, count: count * 4)
        let time = CMTime(value: audioSamples, timescale: CMTimeScale(sampleRate))
        audioSamples += Int64(count)
        queue.async { [self] in
            guard !finished, audioInput.isReadyForMoreMediaData, let audioFormat else { return }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
                                               customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0,
                                               blockBufferOut: &block)
            guard let block else { return }
            data.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                                                     offsetIntoDestination: 0, dataLength: data.count) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: audioFormat,
                                                                 sampleCount: count, presentationTimeStamp: time,
                                                                 packetDescriptions: nil, sampleBufferOut: &sample)
            if let sample { audioInput.append(sample) }
        }
    }

    // MARK: Finishing

    /// Stops, writes the clip and saves it to Photos. `completion` gets a message for the player.
    func finish(completion: @escaping (String) -> Void) {
        session.recordingTap = nil
        let seconds = Double(frameIndex) / Double(fps)
        queue.async { [self] in
            finished = true
            videoInput.markAsFinished()
            audioInput.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: frameIndex, timescale: fps))
            writer.finishWriting { [self] in
                guard writer.status == .completed, seconds > 0.2 else {
                    try? FileManager.default.removeItem(at: url)
                    return DispatchQueue.main.async { completion("Couldn't save the clip") }
                }
                save(completion: completion)
            }
        }
    }

    private func save(completion: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [url, title] status in
            guard status == .authorized || status == .limited else {
                // Kept in the Files app instead.
                let folder = Screenshotter.folder
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let name = "\(title.replacingOccurrences(of: "/", with: "-")) \(Int(Date().timeIntervalSince1970)).mov"
                let moved = (try? FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(name))) != nil
                return DispatchQueue.main.async { completion(moved ? "Clip saved to Files (Photos access is off)" : "Couldn't save the clip") }
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }) { ok, _ in
                try? FileManager.default.removeItem(at: url)
                DispatchQueue.main.async { completion(ok ? "Clip saved to Photos" : "Couldn't save the clip") }
            }
        }
    }
}
