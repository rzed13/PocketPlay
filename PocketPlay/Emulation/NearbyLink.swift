// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation
import MultipeerConnectivity
import UIKit

/// The link cable between two phones. Both phones look for each other nearby
/// (Wi-Fi, peer-to-peer Wi-Fi or Bluetooth: no internet, no accounts); one
/// asks, the other accepts. The one that asked is player 1, the parent.
///
/// Each phone runs its own game, and they trade a small packet a frame
/// (EmuNetLink): the cable is `cableFrames` frames long, so a phone waits only
/// when the other falls further behind than that.
final class NearbyLink: NSObject, ObservableObject {
    static let serviceType = "pp-link"   // NSBonjourServices: _pp-link._tcp and _pp-link._udp
    static let protocolVersion = "1"
    /// About 67 ms each way: room for the network's ups and downs.
    static let cableFrames: Int32 = 4

    /// A phone nearby, and the game it's offering.
    struct Peer: Identifiable, Equatable {
        let id: MCPeerID
        var name: String { id.displayName }
        let game: String
        let family: String
        let version: String
    }

    enum Phase: Equatable {
        case looking
        /// This phone asked `name` and is waiting for an answer.
        case asking(String)
        /// `name`, playing `game`, asks to link.
        case asked(name: String, game: String)
        /// Linked: this phone is player `player` (0 or 1).
        case linked(player: Int, with: String)
        /// The other phone left, or the link couldn't be made.
        case ended(String)
    }

    @Published private(set) var peers: [Peer] = []
    @Published private(set) var phase: Phase = .looking

    let game: Game
    let family: LinkCable.Family
    private let me: MCPeerID
    private let session: MCSession
    private let advertiser: MCNearbyServiceAdvertiser
    private let browser: MCNearbyServiceBrowser
    private var pendingInvitation: ((Bool, MCSession?) -> Void)?
    private var askedPeer: MCPeerID?
    private var other: MCPeerID?

    // Packets from the other phone, for the emulation thread.
    private let inboxLock = NSCondition()
    private var inbox: [Data] = []
    private var otherLeft = false
    private let sendQueue = DispatchQueue(label: "PocketPlay.NearbyLink.send")

    init(game: Game) {
        self.game = game
        family = LinkCable.Family(game.platform) ?? .gba
        me = MCPeerID(displayName: UIDevice.current.name)
        session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        let info = ["game": String(game.title.prefix(60)), "family": family == .gba ? "gba" : "gb",
                    "v": Self.protocolVersion]
        advertiser = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: info, serviceType: Self.serviceType)
        browser = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
        super.init()
        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self
    }

    deinit { leave() }

    var familyKey: String { family == .gba ? "gba" : "gb" }

    func startLooking() {
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
    }

    /// Asks `peer` to link; this phone will be player 1.
    func ask(_ peer: Peer) {
        guard case .looking = phase else { return }
        askedPeer = peer.id
        phase = .asking(peer.name)
        let context = try? JSONEncoder().encode(["game": game.title, "family": familyKey, "v": Self.protocolVersion])
        browser.invitePeer(peer.id, to: session, withContext: context, timeout: 30)
    }

    func answer(_ accept: Bool) {
        guard let pendingInvitation else { return }
        self.pendingInvitation = nil
        pendingInvitation(accept, accept ? session : nil)
        if !accept { phase = .looking }
    }

    /// Goes: tells the other phone, and stops looking.
    func leave() {
        advertiser.stopAdvertisingPeer()
        browser.stopBrowsingForPeers()
        if other != nil { send(Data("BYE".utf8)) }
        session.disconnect()
    }

    // MARK: The emulation thread's side

    /// Sends a packet to the other phone (from any thread).
    func send(_ data: Data) {
        guard let other else { return }
        let session = session
        sendQueue.async { try? session.send(data, toPeers: [other], with: .reliable) }
    }

    /// The packets that have come in, and whether the other phone has gone.
    /// Waits up to `timeout` for one when there are none.
    func takePackets(waiting timeout: TimeInterval) -> (packets: [Data], left: Bool) {
        inboxLock.lock()
        defer { inboxLock.unlock() }
        if inbox.isEmpty && !otherLeft && timeout > 0 { _ = inboxLock.wait(until: Date(timeIntervalSinceNow: timeout)) }
        let packets = inbox
        inbox.removeAll()
        return (packets, otherLeft)
    }

    private func received(_ data: Data) {
        inboxLock.lock()
        if data == Data("BYE".utf8) { otherLeft = true } else { inbox.append(data) }
        inboxLock.broadcast()
        inboxLock.unlock()
    }

    private func lost() {
        inboxLock.lock()
        otherLeft = true
        inboxLock.broadcast()
        inboxLock.unlock()
    }
}

extension NearbyLink: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [self] in
            switch state {
            case .connected:
                guard other == nil else { return }
                other = peerID
                advertiser.stopAdvertisingPeer()
                browser.stopBrowsingForPeers()
                phase = .linked(player: askedPeer == peerID ? 0 : 1, with: peerID.displayName)
            case .notConnected:
                if other == peerID {
                    lost()
                    phase = .ended("\(peerID.displayName) left the link.")
                } else if askedPeer == peerID, case .asking = phase {
                    askedPeer = nil
                    phase = .looking
                }
            default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) { received(data) }
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID,
                 with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID,
                 at localURL: URL?, withError error: Error?) {}
}

extension NearbyLink: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let info = context.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        DispatchQueue.main.async { [self] in
            // Only one at a time, and only a game this one can link with.
            guard case .looking = phase, pendingInvitation == nil, info["family"] == familyKey,
                  info["v"] == Self.protocolVersion else {
                invitationHandler(false, nil)
                return
            }
            pendingInvitation = invitationHandler
            phase = .asked(name: peerID.displayName, game: info["game"] ?? "a game")
        }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { self.phase = .ended("Nearby phones can't be found: \(error.localizedDescription)") }
    }
}

extension NearbyLink: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let peer = Peer(id: peerID, game: info?["game"] ?? "", family: info?["family"] ?? "", version: info?["v"] ?? "")
        DispatchQueue.main.async { [self] in
            peers.removeAll { $0.id == peerID }
            peers.append(peer)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { self.peers.removeAll { $0.id == peerID } }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { self.phase = .ended("Nearby phones can't be found: \(error.localizedDescription)") }
    }
}

/// A game played over a NearbyLink: this phone's session, with each frame run
/// through the link, the other phone's packets in and this phone's out.
final class NearbyGame: ObservableObject {
    /// Shown over the game: waiting on the other phone, or playing alone after it left.
    @Published private(set) var waiting = false
    @Published private(set) var alone = false

    let session: EmulatorSession
    private let nearby: NearbyLink
    private let saveURL: URL
    private var closed = false

    init(nearby: NearbyLink, player: Int, rom: URL, save: URL) throws {
        self.nearby = nearby
        saveURL = save
        // mGBA has the link port for both the GBA and the Game Boy family.
        session = try EmulatorSession(game: nearby.game, romURL: rom, saveURL: save, core: .mgba)
        guard let link = emu_netlink_create(session.core, Int32(player), NearbyLink.cableFrames) else {
            session.close()
            throw LinkCable.LinkError.notLinkable
        }
        OpenGames.shared.insert(saveURL: save)
        var cable: OpaquePointer? = link
        var packet = [UInt8](repeating: 0, count: Int(EMU_NET_LINK_MAX_PACKET))
        var stalled = 0
        let core = session.core
        session.linkedRun = { [weak self, nearby] in
            guard let current = cable else { emu_run_frame(core); return }
            // Wait a little for the other phone before giving up on this frame.
            var (packets, left) = nearby.takePackets(waiting: 0)
            for data in packets { data.withUnsafeBytes { _ = emu_netlink_receive(current, $0.baseAddress, $0.count) } }
            if !emu_netlink_ready(current) && !left {
                (packets, left) = nearby.takePackets(waiting: 0.012)
                for data in packets { data.withUnsafeBytes { _ = emu_netlink_receive(current, $0.baseAddress, $0.count) } }
            }
            if left {
                // Unplugged: the game goes on alone, its save untouched.
                emu_netlink_destroy(current)
                cable = nil
                DispatchQueue.main.async { self?.waiting = false; self?.alone = true }
                emu_run_frame(core)
                return
            }
            guard emu_netlink_ready(current) else {
                stalled += 1
                if stalled == 20 { DispatchQueue.main.async { self?.waiting = true } }
                return
            }
            if stalled >= 20 { DispatchQueue.main.async { self?.waiting = false } }
            stalled = 0
            let length = packet.withUnsafeMutableBufferPointer { emu_netlink_run_frame(current, $0.baseAddress, $0.count) }
            nearby.send(Data(packet[0..<length]))
        }
        self.destroyLink = { cable.map(emu_netlink_destroy); cable = nil }
    }

    private var destroyLink: (() -> Void)?

    deinit { close() }

    func start() { session.start() }

    func setPaused(_ paused: Bool) { session.setPaused(paused) }

    /// Unplugs and closes the game, writing its save.
    func close() {
        guard !closed else { return }
        closed = true
        session.stop()
        _ = emu_flush_save(session.core)
        destroyLink?()
        session.linkedRun = nil
        session.close()
        nearby.leave()
        OpenGames.shared.remove(saveURL: saveURL)
    }
}
