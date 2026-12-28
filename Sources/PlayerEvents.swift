import AppKit

enum PlayerEvents {
    enum Failure: Error { case denied, silent }

    private static func code(_ s: String) -> FourCharCode { s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    private static func property(_ name: String, of owner: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: code("seld"))
        record.setDescriptor(owner, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj "))
    }

    private static func get(_ spec: NSAppleEventDescriptor?, _ target: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        guard let spec else { throw Failure.silent }
        let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("getd"), targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(spec, forKeyword: code("----"))
        let reply: NSAppleEventDescriptor
        do { reply = try event.sendEvent(options: [.waitForReply], timeout: 3) } catch {
            throw (error as NSError).code == -1743 ? Failure.denied : Failure.silent
        }
        if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 {
            throw number == -1743 ? Failure.denied : Failure.silent
        }
        guard let value = reply.paramDescriptor(forKeyword: code("----")) else { throw Failure.silent }
        return value
    }

    enum Answer { case stopped, song(TrackInfo, playing: Bool, position: Double, at: Date) }

    static func ask(pid: pid_t, durationInMs: Bool) throws -> Answer {
        let app = NSAppleEventDescriptor(processIdentifier: pid)
        let root = NSAppleEventDescriptor.null()
        let state = try get(property("pPlS", of: root), app).enumCodeValue
        if state == code("kPSS") { return .stopped }
        guard let song = property("pTrk", of: root) else { throw Failure.silent }
        let title = try get(property("pnam", of: song), app).stringValue ?? ""
        let artist = try get(property("pArt", of: song), app).stringValue ?? ""
        let album = try get(property("pAlb", of: song), app).stringValue ?? ""
        let length = try get(property("pDur", of: song), app).doubleValue
        let position = try get(property("pPos", of: root), app).doubleValue
        let at = Date()
        let again = try get(property("pnam", of: song), app).stringValue ?? ""
        guard !title.isEmpty, again == title, length.isFinite, position.isFinite else { throw Failure.silent }
        let track = TrackInfo(title: title, artist: artist, album: album, duration: durationInMs ? length / 1000 : length)
        return .song(track, playing: state == code("kPSP"), position: position, at: at)
    }
}
