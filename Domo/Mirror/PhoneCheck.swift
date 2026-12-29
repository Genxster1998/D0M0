//
//  PhoneCheck.swift
//  Domo
//
//  Runs what needs a real phone against one: an app in a window, the phone's
//  screen and sound, its files, and KDE Connect through adb. Also reads a page,
//  which needs a real Mac. Nothing shows on it, and none of the app's services
//  start. scripts/check-phone.sh runs this, in a copy of the app with settings
//  and an identity of its own.
//

#if DEBUG
import AppKit
import AVFoundation
import CoreImage
import CoreVideo
import Foundation

enum PhoneCheck {
    private static let options = UserDefaults.standard
    private static var problems = 0

    /// Does its work and ends the process, if that's what the app was started for.
    static func runIfAsked() {
        guard let package = options.string(forKey: "DomoCheckPhone") else { return }
        setlinebuf(stdout)
        guard Bundle.main.bundleIdentifier != "com.genx.domo" else {
            say("This copy would share its settings with the real app.")
            exit(2)
        }
        Task {
            await run(package)
            say(problems == 0 ? "Everything works." : "\(problems) of these didn't work.")
            exit(problems == 0 ? 0 : 1)
        }
        // Not the app's own loop, which would put it in the menu bar.
        RunLoop.main.add(Port(), forMode: .default)
        RunLoop.main.run()
    }

    private static func run(_ package: String) async {
        let parts = (options.string(forKey: "DomoCheckParts") ?? "pages,app,icons,screen,sound,files,calls,search,kde").split(separator: ",")
        if parts.contains("pages") { await checkPages() }
        guard parts != ["pages"] else { return }
        let folder = URL(fileURLWithPath: options.string(forKey: "DomoCheckFolder") ?? NSTemporaryDirectory(), isDirectory: true)
        // With an address, it goes there with an adb server of its own.
        let address = options.string(forKey: "DomoCheckAddress").flatMap { PhoneHost(typed: $0) }
        // Or through the phone's app: its address, port and fingerprint. An adb
        // server that knows no phones shows that nothing goes through adb.
        let door = options.string(forKey: "DomoCheckShizuku").map { $0.split(separator: ",").map(String.init) }
        let isOwnServer = address != nil || door != nil
        let client = ADBClient(port: isOwnServer ? 5038 : ADBClient.usualPort)
        let center = PhoneLinkCenter(client: client, allowsPlain: true)
        center.start()
        defer {
            center.stop()
            if isOwnServer { client.stopServer() }
        }
        if let address {
            await expect("adb runs", within: 10) { center.adb == .ready }
            if case .refused(let reason) = await center.connect(toBestOf: [address]) { say("  \(reason)") }
        }
        if let door {
            guard door.count == 3, let port = UInt16(door[1]), let identity = DeviceIdentity.shared.createSecIdentityProtocol() else {
                return report(false, "Knows where the phone's app is")
            }
            center.take(ShizukuDoor(host: door[0], port: port, fingerprint: door[2], identity: identity), from: "check")
        }
        guard await expect("Found the phone", within: 20, { center.phones.contains { $0.isOnline } }),
              let link = center.phones.first(where: { $0.isOnline }), let route = link.route, let facts = link.facts else { return }
        say("  Android \(facts.android), \(facts.width) × \(facts.height) at \(facts.density) dpi, over \(route.kind.title)")
        if door != nil { report(route.kind == .shizuku, "Goes through Shizuku") }
        let wasAwake = await isAwake(link)
        say("  \(wasAwake ? "Awake" : "Asleep")\(facts.appsNeedPhoneAwake ? ", and has to be awake for app windows" : "")")

        let settings = MirrorSettings(defaults: options)
        if parts.contains("app") {
            let list = FileManager.default.temporaryDirectory.appendingPathComponent("domo-check-apps", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: list) }
            let catalog = AppCatalog(link: link, client: client, folder: list)
            catalog.refresh(force: true)
            await expect("Read its apps", within: 60) { !catalog.isLoading && !catalog.apps.isEmpty }
            say("  \(catalog.apps.count) apps, \(catalog.apps.filter { catalog.icon(for: $0.package) != nil }.count) with an icon")
            if let app = catalog.app(package) {
                await checkApp(MirrorSession(link: link, content: .app(app), client: client, settings: settings), app: app, on: link, client, folder, wasAwake: wasAwake)
            } else {
                report(false, "It has the app \(package)")
            }
        }
        if parts.contains("icons") { await checkIcons(on: route.serial, client) }
        if parts.contains("screen") {
            await checkScreen(MirrorSession(link: link, content: .screen, client: client, settings: settings), on: link)
            await expectAwake(wasAwake, link)
        }
        if parts.contains("sound") { await checkSound(on: route.serial, client) }
        if parts.contains("files") { await checkFiles(on: route.serial, client) }
        if parts.contains("calls") { await checkCalls(on: link, client) }
        if parts.contains("search") { await checkSearch(on: link) }
        if parts.contains("kde"), let device = options.string(forKey: "DomoCheckDevice") {
            await checkKDEConnect(device, on: route.serial, client)
            // The port is given back once the detour is gone, which it is now.
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: - Pages

    /// Without the phone's camera: a page that lies there upside down has to be
    /// found, be there at once, and end up upright and with its text. macOS may
    /// still have to get ready for that.
    private static func checkPages() async {
        let text = ["Rental Agreement", "The studio on the second floor is let from", "the first of March. The rent is due on the", "third working day of every month."]
        guard let page = draw(text), let picture = photograph(page) else { return report(false, "Drew a page") }
        let before = memory
        await scan(picture, with: text)
        say("  Uses \(memory - before) MB for that")

        // How long each step takes from now on.
        var start = Date()
        func time() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        for way in PageReader.Way.allCases {
            start = Date()
            let lines = PageReader.lines(in: page, by: way), read = time()
            let right = text.filter { line in lines.contains { $0.text == line } }
            say("  \(way): \(right.count) of \(text.count) lines right in \(read) ms")
        }
        start = Date()
        let guesses = (0..<4).map { side -> Int in
            let photo = CIImage(cgImage: page).oriented(PageFinder.orientation(-side))
            return PageFinder.context.createCGImage(photo, from: photo.extent).map { PageReader.turns(for: $0, by: PageReader.prepare()) } ?? -1
        }
        report(guesses == [0, 1, 2, 3], "Knows which way up pages are (\(time() / 4) ms each)")
        try? await Task.sleep(for: .seconds(5))
        say("  Keeps \(memory - before) MB afterwards")
    }

    private static func scan(_ picture: CVPixelBuffer, with text: [String]) async {
        let start = Date()
        func time() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        let preparing = Task { (try? await Background.run { PageReader.prepare() }) ?? .quick }

        report(PageFinder.corners(in: picture, turns: 1) != nil, "Found a page (\(time()) ms)")
        let first = time()
        _ = PageFinder.corners(in: picture, turns: 1)
        say("  Finding it again took \(time() - first) ms")

        let settings = ScanSettings(defaults: options)
        (settings.mode, settings.isAutomatic, settings.clicks, settings.buzzes) = (.document, false, false, false)
        let model = ScanModel(camera: ScanCamera(link: MirrorDemo.show()), settings: settings, storage: MirrorSettings(defaults: options))
        model.camera.showDemo(picture)
        model.isVisible = true
        model.open()
        defer { model.close() }
        model.shoot()
        await expect("Took it", within: 60) { model.pages.contains { model.faces[$0.id] != nil } }
        say("  macOS \(PageReader.way == nil ? "wasn't ready to read yet" : "was ready to read by then"), after \(time()) ms")
        let way = await preparing.value
        report(way == .exact, "macOS can read (\(time()) ms)")
        await model.settle()
        report(model.pages.map(\.turns) == [2], "Turned the page upright")
        let found = model.text()
        report(text.allSatisfy { found.contains($0) }, "Read it (\(time()) ms)")
    }

    private static func draw(_ text: [String]) -> CGImage? {
        guard let canvas = CGContext(data: nil, width: 1240, height: 1754, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 1240, height: 1754))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
        for (index, line) in text.enumerated() {
            (line as NSString).draw(at: CGPoint(x: 120, y: 1400 - index * 90), withAttributes: [.font: NSFont.systemFont(ofSize: index == 0 ? 84 : 44)])
        }
        NSGraphicsContext.current = nil
        return canvas.makeImage()
    }

    /// The page upside down on a table, the way a phone sends that.
    private static func photograph(_ page: CGImage) -> CVPixelBuffer? {
        let table = CIImage(color: CIColor(red: 0.2, green: 0.14, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 1500, height: 2000))
        let photo = CIImage(cgImage: page)
            .transformed(by: CGAffineTransform(translationX: -620, y: -877))
            .transformed(by: CGAffineTransform(rotationAngle: .pi + 0.08).scaledBy(x: 0.8, y: 0.8))
            .transformed(by: CGAffineTransform(translationX: 750, y: 1000))
            .composited(over: table).cropped(to: table.extent)
            .oriented(PageFinder.orientation(-1))
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(photo.extent.width), Int(photo.extent.height), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()] as CFDictionary, &created)
        guard let picture = created else { return nil }
        PageFinder.context.render(photo.transformed(by: CGAffineTransform(translationX: -photo.extent.minX, y: -photo.extent.minY)), to: picture)
        return picture
    }

    /// In megabytes, as Activity Monitor counts it.
    private static var memory: Int {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    // MARK: - Its own screen

    private static func isAwake(_ link: PhoneLink) async -> Bool { (try? await link.powerReport())?.isAwake ?? false }

    /// It takes a moment to doze off.
    private static func expectAwake(_ wanted: Bool, _ link: PhoneLink) async {
        var isRight = false
        for _ in 0..<20 {
            let awake = await isAwake(link)
            isRight = awake == wanted
            if isRight { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        report(isRight, wanted ? "The phone is still awake" : "The phone sleeps again")
    }

    /// Whether the panel itself is on, which Android doesn't always know.
    private static func isLit(_ link: PhoneLink) async -> Bool {
        (try? await link.run("dumpsys SurfaceFlinger --displays | grep -m1 powerMode").text.contains("=On")) ?? false
    }

    // MARK: - An app's window

    private static func checkApp(_ session: MirrorSession, app: PhoneApp, on link: PhoneLink, _ client: ADBClient, _ folder: URL, wasAwake: Bool) async {
        var starts = 0
        session.onPictureSize = { if !$0 { starts += 1 } }
        session.fit(CGSize(width: 400, height: 780))
        session.start()
        guard await expect("Opened \(app.name)", within: 25, { session.isLive }) else {
            say("  \(session.phase)")
            session.finish()
            return await session.finished()
        }
        await keepPicture(of: session, as: "1-opened", in: folder)
        let isLitNow = await isLit(link)
        report(isLitNow == wasAwake, wasAwake ? "The phone's own screen stayed on" : "The phone's own screen stayed dark")

        await checkTouches(session, folder)

        if let serial = link.route?.serial { await checkRecording(session, on: serial, client) }

        let size = session.pictureSize
        session.fit(CGSize(width: 640, height: 520))
        await expect("Resized it") { session.matchesWindow && session.pictureSize != size }
        await keepPicture(of: session, as: "3-resized", in: folder)

        for step in 1...40 {
            session.fit(CGSize(width: 640 - step * 5, height: 520 + step * 6))
            try? await Task.sleep(for: .milliseconds(16))
        }
        await expect("Followed a window being dragged") { session.matchesWindow && !session.isAwaitingResize }
        session.setZoom(1.3)
        await keepPicture(of: session, as: "4-zoomed", in: folder)

        // Meanwhile the app is on the phone's own screen. That's no way to
        // treat someone who is using it.
        if !wasAwake || options.bool(forKey: "DomoCheckInterrupts") {
            let task = await taskId(of: app, on: link)
            let before = starts
            session.restart()
            await expect("Went on after an interruption", within: 25) { starts > before }
            await keepPicture(of: session, as: "5-interrupted", in: folder)
            let same = await taskId(of: app, on: link)
            report(task != nil && task == same, "The app is still the same one")
        }

        session.finish()
        await session.finished()
        let left = await taskId(of: app, on: link)
        report(left == nil, "Closed it, and nothing stayed open on the phone")
        // It waits a while for another window before it lets the phone sleep.
        await expect("Let go of the phone", within: link.waker.grace + 8) { !link.isInUse }
        await expectAwake(wasAwake, link)
    }

    /// Films the app for a few seconds. The phone's sound goes on there too, and
    /// isn't played here.
    private static func checkRecording(_ session: MirrorSession, on serial: String, _ client: ADBClient) async {
        let listeners = SoundListeners()
        var options = ScrcpyOptions()
        options.video = nil
        options.staysActive = false
        options.sound = .init(codec: .raw, alsoOnPhone: true)
        let request = options
        let server = try? await Background.run { try ScrcpyServer.start(request, on: serial, adb: client) }
        if let socket = server?.audio {
            Background.thread("check.sound") {
                let decoder = SoundDecoder(codec: .raw, ring: SoundRing(), listeners: listeners)
                _ = try? socket.read(4)
                while let event = try? ScrcpyStream.next(from: socket) { if case .packet(let packet) = event { decoder.decode(packet) } }
            }
        }
        var film: Recorder.Result?
        session.onRecorded = { film = $0 }
        session.startRecording(with: listeners) { FileManager.default.temporaryDirectory.appendingPathComponent("domo-check-\(UUID().uuidString).mp4") }
        try? await Task.sleep(for: .seconds(3.5))
        session.stopRecording()
        await expect("Filmed it", within: 15) { film != nil }
        server?.stop()
        defer { film?.files.forEach { try? FileManager.default.removeItem(at: $0) } }
        guard let file = film?.files.first else { return report(false, "There's a file: \(film?.problem ?? "no reason given")") }
        let asset = AVURLAsset(url: file), seconds = (try? await asset.load(.duration).seconds) ?? 0
        let kinds = ((try? await asset.load(.tracks)) ?? []).map(\.mediaType), bytes = (try? Data(contentsOf: file).count) ?? 0
        report((2.5...6).contains(seconds) && kinds.contains(.video) && kinds.contains(.audio), "The film has a picture and sound")
        say("  \(String(format: "%.1f", seconds)) s, \(bytes / 1000) KB")
    }

    /// Goes to another one of the tabs at the bottom, and then back to the one
    /// that was open, as the app remembers it.
    private static func checkTouches(_ session: MirrorSession, _ folder: URL) async {
        let first = session.output.image(limit: 200), size = session.pictureSize
        func isElsewhere(afterTapping tab: Double) async -> Bool {
            let point = PicturePoint(x: Int32(size.width * tab), y: Int32(size.height * 0.95), width: UInt16(size.width), height: UInt16(size.height))
            session.send(.touch(.down, at: point))
            try? await Task.sleep(for: .milliseconds(60))
            session.send(.touch(.up, at: point))
            try? await Task.sleep(for: .seconds(1.2))
            return difference(first, session.output.image(limit: 200)) > 0.5
        }
        // The first of these may be the one that's open.
        var works = await isElsewhere(afterTapping: 0.62)
        if !works { works = await isElsewhere(afterTapping: 0.38) }
        await keepPicture(of: session, as: "2-touched", in: folder)
        report(works, "It takes touches")
        guard works else { return }
        for tab in [0.62, 0.12, 0.88, 0.38] {
            let isBack = await !isElsewhere(afterTapping: tab)
            if isBack { return }
        }
        say("  The app is on another tab now")
    }

    /// The Android task an app runs in. A new one means that it started over.
    private static func taskId(of app: PhoneApp, on link: PhoneLink) async -> Int? {
        guard let list = try? await link.run("am stack list").text else { return nil }
        for line in list.split(whereSeparator: \.isNewline) {
            if let match = line.firstMatch(of: #/taskId=(\d+): ([^\/\s]+)\//#), match.2 == app.package { return Int(match.1) }
        }
        return nil
    }

    // MARK: - Everything else

    private static func checkScreen(_ session: MirrorSession, on link: PhoneLink) async {
        session.start()
        guard await expect("Mirrored the screen", within: 25, { session.isLive }) else {
            say("  \(session.phase)")
            return session.stop()
        }
        try? await Task.sleep(for: .seconds(1))
        // What it shows is nobody's business, only whether it shows something.
        say("  \(Int(session.pictureSize.width)) × \(Int(session.pictureSize.height)), \(contrast(of: session.output.image(limit: 200)) > 12 ? "with a picture" : "blank")")
        say("  Answers in \(link.latency.map { "\(Int($0 * 1000)) ms" } ?? "–")")
        let png = await session.screenshot()
        let picture = png.flatMap { NSBitmapImageRep(data: $0) }
        report(picture != nil, "Took a screenshot")
        say("  \(picture?.pixelsWide ?? 0) × \(picture?.pixelsHigh ?? 0)")
        session.finish()
        await expect("Stopped") { !link.isInUse }
    }

    private static func checkSound(on serial: String, _ client: ADBClient) async {
        for codec in [AudioCodec.raw, .aac] {
            var options = ScrcpyOptions()
            options.video = nil
            options.staysActive = false
            // Whatever plays on the phone goes on there.
            options.sound = .init(codec: codec, alsoOnPhone: true)
            let request = options
            do {
                let (seconds, wait) = try await Background.run { () throws -> (Double, Double) in
                    let start = Date()
                    let server = try ScrcpyServer.start(request, on: serial, adb: client)
                    defer { server.stop() }
                    guard let socket = server.audio else { return (0, 0) }
                    socket.setReadTimeout(10)
                    guard AudioCodec(streamId: try socket.read(4).bigEndian(UInt32.self)) == codec else { return (0, 0) }
                    let ring = SoundRing()
                    let decoder = SoundDecoder(codec: codec, ring: ring)
                    let left = UnsafeMutablePointer<Float>.allocate(capacity: 240), right = UnsafeMutablePointer<Float>.allocate(capacity: 240)
                    defer {
                        left.deallocate()
                        right.deallocate()
                    }
                    var frames = 0
                    // Encoders take their time to start.
                    var first: Date?
                    while first.map({ Date().timeIntervalSince($0) < 1.5 }) ?? true {
                        if case .packet(let packet) = try ScrcpyStream.next(from: socket) {
                            decoder.decode(packet)
                            first = first ?? Date()
                        }
                        while ring.read(left: left, right: right, frames: 240) { frames += 240 }
                    }
                    return (Double(frames) / SoundRing.rate, first?.timeIntervalSince(start) ?? 0)
                }
                report(seconds > 1, "Got its sound as \(codec.rawValue)")
                say("  \(String(format: "%.1f s of it in 1.5 s, after %.1f s", seconds, wait))")
            } catch {
                report(false, "Got its sound as \(codec.rawValue): \(error.localizedDescription)")
            }
        }
    }

    /// Without pressing anything, whatever the phone is doing.
    private static func checkCalls(on link: PhoneLink, _ client: ADBClient) async {
        for order in CallControl.Order.allCases {
            let harmless = order.command.replacingOccurrences(of: "input keyevent", with: "echo")
            let answer = (try? await link.run(harmless, timeout: 6).text)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            report(answer == "late", "There's no call to \(order)\(answer == "late" ? "" : ": \(answer)")")
        }
        guard let serial = link.route?.serial else { return }
        let buttons = VolumeButtons(on: serial, client: client) {}
        try? await Task.sleep(for: .seconds(1.5))
        report(!buttons.hasEnded, "It tells when its volume buttons are pressed")
        buttons.stop()
        await link.readEncoders()
        report(link.encoders.map { !$0.video.isEmpty && !$0.sound.isEmpty } ?? false, "Listed its encoders")
        say("  \(link.encoders?.video.count ?? 0) for pictures, \(link.encoders?.sound.count ?? 0) for sound")
    }

    /// How much there is, and nothing of what it says.
    private static func checkSearch(on link: PhoneLink) async {
        let directory = PhoneDirectory(link: link)
        directory.refresh()
        await expect("Read its contacts", within: 20) { directory.textApp != nil }
        let people = directory.entries.values
        say("  \(people.count) people, \(people.filter { !$0.chats.isEmpty }.count) of them in chat apps, \(directory.handlers.count) kinds of chats with an app")
        let found = await directory.messages(with: SearchWords("a"))
        say("  \(found.count) messages with an a in them")
    }

    /// The way that works without root.
    private static func checkIcons(on serial: String, _ client: ADBClient) async {
        do {
            let start = Date()
            let icons = try await Background.run { try AndroidIcons.read(from: serial, adb: client) }
            let time = Int(Date().timeIntervalSince(start) * 1000)
            let drawn = icons.compactMap { $0.icon.flatMap { CIImage(data: $0) } }
            report(!icons.isEmpty && drawn.count == icons.count && icons.allSatisfy { !$0.name.isEmpty }, "Android told the names and icons of its apps")
            say("  \(icons.count) in \(time) ms, \(drawn.count) of them with an icon")
        } catch {
            report(false, "Android told the names and icons of its apps: \(error.localizedDescription)")
        }
    }

    private static func checkFiles(on serial: String, _ client: ADBClient) async {
        do {
            let transport = ADBTransport(address: nil, port: client.port) { serial }
            let files = try await transport.list(PhoneFiles.rootPath)
            report(!files.isEmpty, "Listed its files")

            // One of its own there and back, then it's gone again.
            guard let downloads = files.first(where: { $0.isDirectory && $0.name == "Download" }) else { return }
            let content = Data((0..<3_000_000).map { _ in UInt8.random(in: 0...255) })
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("domo-check-\(UUID().uuidString)")
            try content.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let sent = try await transport.upload(from: handle.fileDescriptor, size: Int64(content.count), folder: downloads.path,
                                                  name: file.lastPathComponent, modified: nil)
            let moved = try await transport.move(sent.path, toFolder: downloads.path, name: "it's \(file.lastPathComponent)")
            let part = try await transport.read(moved.path, offset: 1_000_000, length: 500_000)
            report(part == content[1_000_000..<1_500_000], "Sent a file, renamed it, and read from the middle of it")
            try await transport.delete(moved.path, isDirectory: false)
            let isGone = try await !transport.list(downloads.path).contains { $0.name.contains(file.lastPathComponent) }
            report(isGone, "Deleted it again")
        } catch {
            report(false, "Listed its files: \(error.localizedDescription)")
        }
    }

    /// As far as it goes without pairing: the phone's KDE Connect answers, and
    /// says who it is over the encrypted connection.
    private static func checkKDEConnect(_ deviceId: String, on serial: String, _ client: ADBClient) async {
        let detour = ADBDetour(client: client, serial: serial)
        guard let port = detour.port(to: UDPDiscoveryService.defaultPort) else { return report(false, "Got a port for KDE Connect") }
        let connection = DeviceConnection(host: "127.0.0.1", port: Int(port), targetDeviceId: deviceId, isOutgoing: true, detour: detour)
        connection.connect()
        await expect("Reached KDE Connect through adb", within: 15) { connection.peerDeviceInfo != nil }
        say("  \(connection.peerDeviceInfo?.deviceName ?? "Nobody there")")
        let own = try? await Background.run { detour.port(from: 1739) }
        report(own != nil, "The phone has a port for this Mac's files")
        connection.disconnect()
    }

    // MARK: - Saying so

    private static func say(_ text: String) { print(text) }

    private static func report(_ isSo: Bool, _ what: String) {
        if !isSo { problems += 1 }
        say("\(isSo ? "✓" : "✗") \(what)")
    }

    /// Waits until something is so, and says how long that took.
    @discardableResult
    private static func expect(_ what: String, within seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let start = Date()
        while !condition() {
            if Date().timeIntervalSince(start) > seconds {
                report(false, what)
                return false
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        report(true, "\(what) (\(Int(Date().timeIntervalSince(start) * 1000)) ms)")
        return true
    }

    // MARK: - Pictures

    private static func keepPicture(of session: MirrorSession, as name: String, in folder: URL) async {
        // Android animates.
        try? await Task.sleep(for: .seconds(1.5))
        guard let image = session.output.image() else { return }
        say("  \(name): \(image.width) × \(image.height)")
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// A picture in 48 × 48 shades of grey.
    private static func shades(of image: CGImage?) -> [Int] {
        guard let image, let context = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 48,
                                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 48, height: 48))
        guard let data = context.data else { return [] }
        return UnsafeRawBufferPointer(start: data, count: 48 * 48).map { Int($0) }
    }

    private static func contrast(of image: CGImage?) -> Int {
        let tones = shades(of: image)
        return (tones.max() ?? 0) - (tones.min() ?? 0)
    }

    /// How far apart two pictures are on average, out of 255.
    private static func difference(_ one: CGImage?, _ other: CGImage?) -> Double {
        let first = shades(of: one), second = shades(of: other)
        guard !first.isEmpty, first.count == second.count else { return 0 }
        return Double(zip(first, second).reduce(0) { $0 + abs($1.0 - $1.1) }) / Double(first.count)
    }
}
#endif
