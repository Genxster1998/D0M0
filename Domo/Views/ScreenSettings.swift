//
//  ScreenSettings.swift
//  Domo
//
//  Settings › Screen: phone windows, and everything about how scrcpy captures
//  the phone. What nobody chose stays automatic, and says what that is.
//

import AppKit
import SwiftUI

enum ScreenPage: String, CaseIterable, Identifiable {
    case general, picture, sound, control, phone, expert

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

struct ScreenSettings: View {
    @Binding var page: ScreenPage

    var body: some View {
        let settings = MirrorSettings.shared
        VStack(spacing: 0) {
            Picker("Page", selection: $page) {
                ForEach(ScreenPage.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            Group {
                switch page {
                case .general: GeneralPage(settings: settings)
                case .picture: PicturePage(settings: settings)
                case .sound: SoundPage(settings: settings)
                case .control: ControlPage(settings: settings)
                case .phone: PhonePage(settings: settings)
                case .expert: ExpertPage(settings: settings)
                }
            }
            .formStyle(.compact)
        }
        // Its encoders are part of the choices.
        .keepsConnected(settings.isEnabled ? currentPhone : nil)
    }
}

/// The phone that the pages are about: its connection decides what automatic
/// means, and its encoders are the ones to choose from.
private var currentPhone: PhoneLink? { DomoAppModel.shared.currentPhone }
private var currentRoute: RouteKind { currentPhone?.route?.network ?? .local }

// MARK: - General

private struct GeneralPage: View {
    @Bindable var settings: MirrorSettings
    @AppStorage(AppCatalog.rootKey) private var usesRoot = true
    /// Goes up when adb's place changes, as nothing else says so.
    @State private var adbVersion = 0

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.isEnabled) {
                    Text("Phone screens and apps")
                    Text("Shows an Android phone's screen, and opens its apps in windows of their own. The phone needs USB debugging.")
                }
            }

            Section("Windows") {
                Toggle(isOn: $settings.hasDockIcons) {
                    Text("An icon in the Dock for each")
                    Text("With the app's own picture. ⌘Tab goes to them too.")
                }
                Toggle(isOn: $settings.keepsPlaces) {
                    Text("Open them where they were last")
                    Text("Otherwise they open in the middle of the screen, next to each other.")
                }
                Toggle("Keep new ones on top", isOn: $settings.keepsOnTop)
                LabeledContent {
                    HStack(spacing: 6) {
                        if settings.chosenFolder != nil { Button("Reset") { settings.chosenFolder = nil } }
                        Button("Choose…", action: chooseFolder)
                    }
                } label: {
                    Text("Save screenshots, recordings and scans to")
                    Text(settings.chosenFolder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Pictures, Movies and Documents")
                }
            }
            .disabled(!settings.isEnabled)

            Section("Energy") {
                ChoiceRow(title: "Keep this Mac's display on", selection: $settings.displayWatch, choices: DisplayWatch.allCases, name: \.title)
                ChoiceRow(title: "Let go of the phone", detail: "When the window with its screen has been out of sight that long. The phone may sleep then.",
                          selection: $settings.rest, choices: RestChoice.allCases, name: \.title)
            }
            .disabled(!settings.isEnabled)

            Section {
                LabeledContent {
                    HStack(spacing: 6) {
                        if UserDefaults.standard.string(forKey: ADBTool.pathKey) != nil {
                            Button("Find It") {
                                UserDefaults.standard.removeObject(forKey: ADBTool.pathKey)
                                adbChanged()
                            }
                            .help("Look for adb where it's usually installed")
                        }
                        Button("Choose…") { if ADBTool.choose() { adbChanged() } }
                    }
                } label: {
                    Text("adb")
                    Text(ADBTool.path ?? "Not found. Install it with: brew install android-platform-tools")
                }
                .id(adbVersion)
                Toggle(isOn: $settings.allowsPlainADB) {
                    Text("Allow unencrypted adb over Wi-Fi")
                    Text("Others on the same network could then see the phone's screen and what you type. Only used if USB, Tailscale and Shizuku aren't there, and never for the phone's PIN.")
                }
                Toggle(isOn: $usesRoot) {
                    Text("Use root")
                    Text("Takes names and icons of apps from the phone's launcher, just as they look there. Without root, Android tells them.")
                }
            } header: {
                Text("Access")
            } footer: {
                Text("Domo reaches the phone over USB, Tailscale or Shizuku, and goes back to the best one by itself. Nothing passes through a server.")
            }
            .disabled(!settings.isEnabled)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.screenshotFolder
        panel.message = "Choose where screenshots, recordings and scans are saved"
        panel.prompt = "Choose"
        if panel.runModal() == .OK { settings.chosenFolder = panel.url }
    }

    private func adbChanged() {
        adbVersion += 1
        PhoneLinkCenter.shared.retry()
    }
}

// MARK: - Picture

private struct PicturePage: View {
    @Bindable var settings: MirrorSettings

    /// What Domo takes where nothing is chosen.
    private var usual: ScrcpyOptions.Video { settings.resolvedQuality(over: currentRoute).video(strain: 0) }
    private var displayScale: Double { Double(NSScreen.main?.backingScaleFactor ?? 2) }

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: "Quality", selection: $settings.quality, choices: MirrorQuality.allCases, name: \.title)
                OptionalRow(title: "Codec", detail: "H.265 needs about half the data for the same picture.",
                            selection: $settings.tuning.codec, usual: usual.codec.title, choices: VideoCodec.allCases, name: \.title)
                    .disabled(settings.tuning.encoder != nil)
                NumberRow(title: "Bit rate", unit: "Mbit/s", value: $settings.tuning.bitRate, usual: NumberRow.text(Double(usual.bitRate) / 1e6),
                          range: 0.1...200, presets: [1, 2, 4, 8, 12, 20, 30, 50])
                NumberRow(title: "Frame rate", unit: "fps", value: $settings.tuning.frameRate, usual: "\(usual.maxFPS)", range: 0...240,
                          presets: [15, 24, 30, 60, 90, 120, 0], names: [0: "No limit"])
                NumberRow(title: "Longest side", detail: "Of the phone's screen.", unit: "px", value: $settings.tuning.longestSide,
                          usual: usual.maxSize == 0 ? "All" : "\(usual.maxSize)", range: 0...8192,
                          presets: [720, 1024, 1280, 1600, 1920, 2400, 0], names: [0: "All"])
                NumberRow(title: "Detail of app windows", detail: "Pixels per point. This Mac's display shows \(NumberRow.text(displayScale)). Automatic matches the phone's own screen, so that apps keep their proportions.",
                          unit: "×", value: $settings.tuning.density, usual: "Phone", range: 0.5...4, presets: [1, 1.5, 2, 3])
            } header: {
                Text("Quality")
            } footer: {
                Text("Automatic is sharp over USB, balanced on the local network and light over Tailscale. It takes a step down when the connection can't keep up, and in Low Power Mode. Now: \(currentRoute.title).")
            }

            Section("Motion") {
                NumberRow(title: "Smooth out", detail: "Holds pictures back that long, so that uneven ones come evenly.", unit: "ms",
                          value: $settings.tuning.smoothing.orNil, usual: "0", range: 0...1000, presets: [20, 50, 100, 200], automatic: "Off")
            }

            Section("The phone's encoder") {
                EncoderRow(encoder: $settings.tuning.encoder)
                TextRow(title: "Its options", detail: "For Android's MediaCodec, separated by commas.", prompt: "i-frame-interval=2",
                        text: $settings.tuning.encoderOptions)
                OptionalRow(title: "Round sizes to", detail: "Some encoders only take multiples of 8 or 16.", selection: $settings.tuning.alignment,
                            usual: nil, choices: [1, 2, 4, 8, 16], name: { "\($0) px" })
                Toggle(isOn: $settings.tuning.ignoresEncoderLimits) {
                    Text("Ignore its limits")
                    Text("Asks for the size anyway when the encoder says that it can't.")
                }
                Toggle(isOn: $settings.tuning.insistsOnSize) {
                    Text("Insist on the size")
                    Text("Otherwise a smaller picture is tried when one fails.")
                }
            }

            Section("The phone's screen") {
                ChoiceRow(title: "Which way up", selection: $settings.tuning.orientation, choices: CaptureOrientation.allCases, name: \.title)
                Toggle(isOn: $settings.tuning.locksOrientation) {
                    Text("Keep it that way")
                    Text("The picture doesn't turn along with the phone.")
                }
                TextRow(title: "Only a part of it", detail: hasBadCrop ? "This needs four numbers with colons between them." : "Width : height : from the left : from the top, in pixels.",
                        prompt: "1080:1200:0:600", isWrong: hasBadCrop, text: $settings.tuning.crop)
                NumberRow(title: "Tilt", unit: "°", value: $settings.tuning.angle.orNil, usual: "0", range: -180...180, presets: [-10, -5, 5, 10],
                          automatic: "None")
            }
        }
        .disabled(!settings.isEnabled)
    }

    private var hasBadCrop: Bool { !settings.tuning.crop.isEmpty && settings.tuning.checkedCrop == nil }
}

/// The encoders that the phone has, which it's asked for once.
private struct EncoderRow: View {
    @Binding var encoder: MirrorTuning.Encoder?

    var body: some View {
        let phone = currentPhone, entries = phone?.encoders?.video ?? []
        LabeledContent {
            Picker("Encoder", selection: $encoder) {
                Text("Automatic").tag(MirrorTuning.Encoder?.none)
                // Of another phone, or not known yet.
                if let encoder, !entries.contains(where: { $0.name == encoder.name }) { Text(encoder.name).tag(Optional(encoder)) }
                ForEach(VideoCodec.allCases) { codec in
                    let these = entries.filter { $0.codec == codec.rawValue }
                    if !these.isEmpty {
                        Section(codec.title) {
                            ForEach(these) { entry in
                                Text(entry.name + (entry.isSoftware ? " (software)" : "")).tag(Optional(MirrorTuning.Encoder(codec: codec, name: entry.name)))
                            }
                        }
                    }
                }
            }
            .fixedSize()
            .menuText()
        } label: {
            Text("Encoder")
            Text(phone?.encoders != nil ? "Chooses the codec too." : phone?.isWithinReach == true ? "Asking the phone…" : "The list comes from the phone once it's connected.")
        }
        .task(id: phone?.route?.serial) { await phone?.readEncoders() }
    }
}

// MARK: - Sound

private struct SoundPage: View {
    @Bindable var settings: MirrorSettings

    private var isSlow: Bool { currentRoute == .tailscale }
    private var codec: AudioCodec { settings.tuning.sound(isSlow: isSlow, alsoOnPhone: false).codec }

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: "Plays on", selection: $settings.sound, choices: MirrorSoundPlace.allCases, name: \.title)
                ChoiceRow(title: "What to play", selection: $settings.tuning.soundSource, choices: SoundSource.allCases, name: \.title)
                    .disabled(settings.sound == .phone)
            } header: {
                Text("Sound")
            } footer: {
                if settings.sound == .both, !settings.tuning.soundSource.canDouble {
                    Text("Only what apps play can go to both.")
                } else {
                    Text("Apps can keep their sound from being captured, which some for music do. Everything it plays has them too, while the phone itself is silent. Microphones and calls depend on the phone.")
                }
            }

            Section("Quality") {
                OptionalRow(title: "Codec", selection: $settings.tuning.soundCodec, usual: (isSlow ? AudioCodec.aac : .raw).title,
                            choices: AudioCodec.allCases, name: \.title)
                NumberRow(title: "Bit rate", unit: "kbit/s", value: $settings.tuning.soundBitRate, usual: "128", range: 8...512, presets: [64, 96, 128, 192, 256])
                    .disabled(codec == .raw)
                NumberRow(title: "Buffer", detail: "A long one gets over a bad connection, a short one is closer to the picture.", unit: "ms",
                          value: $settings.tuning.soundDelay, usual: NumberRow.text(PhoneSound.Wish.usualDelay(isSlow: isSlow) * 1000), range: 10...600,
                          presets: [20, 40, 60, 100, 160, 300])
            }
            .disabled(settings.sound == .phone)

            Section("The phone's encoder") {
                TextRow(title: "Encoder", detail: encoders.isEmpty ? nil : "The phone has \(encoders.formatted(.list(type: .and))).", prompt: "Automatic",
                        text: $settings.tuning.soundEncoder)
                TextRow(title: "Its options", detail: "For Android's MediaCodec, separated by commas.", prompt: "None", text: $settings.tuning.soundEncoderOptions)
            }
            .disabled(settings.sound == .phone || codec == .raw)
        }
        .disabled(!settings.isEnabled)
        .task(id: currentPhone?.route?.serial) { await currentPhone?.readEncoders() }
    }

    private var encoders: [String] { (currentPhone?.encoders?.sound ?? []).filter { $0.codec == codec.rawValue }.map(\.name) }
}

// MARK: - Control

private struct ControlPage: View {
    @Bindable var settings: MirrorSettings

    private var typing: String {
        switch settings.tuning.keyboard {
        case .text: "Every keyboard layout and input method of this Mac works."
        case .keys: "For games and shortcuts: keys go down and up on the phone as they do here."
        case .hardware: "Android sees a keyboard plugged in, with a layout to choose on the phone."
        }
    }

    var body: some View {
        Form {
            Section("Keyboard") {
                ChoiceRow(title: "Typing sends", detail: typing, selection: $settings.tuning.keyboard, choices: KeyboardMode.allCases, name: \.title)
                if settings.tuning.keyboard == .hardware {
                    LabeledContent("Its layout") {
                        Button("Choose on the Phone") {
                            Task { try? await currentPhone?.run("am start -a android.settings.HARD_KEYBOARD_SETTINGS") }
                        }
                        .disabled(currentPhone?.isOnline != true)
                    }
                }
                Toggle("Repeat keys that are held down", isOn: $settings.tuning.repeatsKeys)
                Toggle(isOn: $settings.tuning.pastesAsKeys) {
                    Text("Type what is pasted")
                    Text("For fields that take nothing from the clipboard.")
                }
            }

            Section("Mouse") {
                click("Right click", $settings.tuning.rightClick)
                click("Middle click", $settings.tuning.middleClick)
                click("Fourth button", $settings.tuning.fourthClick)
                click("Fifth button", $settings.tuning.fifthClick)
                LabeledContent("Scrolling speed") {
                    HStack(spacing: 8) {
                        Slider(value: $settings.tuning.scrollSpeed, in: 0.25...3)
                            .frame(width: 150)
                        Text("\(NumberRow.text((settings.tuning.scrollSpeed * 100).rounded() / 100))×")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                Toggle(isOn: $settings.tuning.sendsPointer) {
                    Text("Send the pointer")
                    Text("Apps see it pass over things, as with a mouse on the phone.")
                }
            }
        }
        .disabled(!settings.isEnabled)
    }

    private func click(_ title: String, _ action: Binding<ClickAction>) -> some View {
        ChoiceRow(title: title, selection: action, choices: ClickAction.allCases, name: \.title)
    }
}

// MARK: - The phone

private struct PhonePage: View {
    @Bindable var settings: MirrorSettings

    var body: some View {
        Form {
            Section("While its screen is on this Mac") {
                Toggle(isOn: $settings.turnsScreenOff) {
                    Text("Keep it dark")
                    Text("It stays unlocked and goes on working.")
                }
                Toggle("Wake it up at the start", isOn: $settings.tuning.wakesPhone)
                Toggle("Keep it from sleeping", isOn: $settings.tuning.keepsAwake)
                NumberRow(title: "Sleep after", detail: settings.tuning.keepsAwake ? "Not while it's kept from sleeping." : nil, unit: "s",
                          value: $settings.tuning.screenTimeout, usual: "as usual", range: 5...86400, presets: [15, 30, 60, 300, 600])
                    .disabled(settings.tuning.keepsAwake)
                Toggle("Turn it off afterwards", isOn: $settings.tuning.turnsOffAfterwards)
                Toggle(isOn: $settings.tuning.showsTouches) {
                    Text("Mark touches")
                    Text("Shows where fingers touch the phone.")
                }
            }

            Section("Apps in windows") {
                Toggle(isOn: $settings.closesApps) {
                    Text("Close them with their windows")
                    Text("Otherwise an app stays open on the phone when its window is closed.")
                }
                Toggle(isOn: $settings.tuning.startsAfresh) {
                    Text("Start them afresh")
                    Text("Ends an app first that is open on the phone already.")
                }
                ChoiceRow(title: "The phone's keyboard", detail: "Typing on this Mac works either way.", selection: $settings.tuning.keyboardPlace,
                          choices: PhoneKeyboardPlace.allCases, name: \.title)
                Toggle(isOn: $settings.tuning.showsSystemBars) {
                    Text("Show Android's bars")
                    Text("For status and navigation, in every window.")
                }
            }
        }
        .disabled(!settings.isEnabled)
    }
}

// MARK: - Expert

private struct ExpertPage: View {
    @Bindable var settings: MirrorSettings
    /// Which kind of window the server's options are shown for.
    @State private var kind = MirrorSession.Kind.screen

    var body: some View {
        let bad = settings.tuning.extraOptions.bad
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("More options for scrcpy's server")
                    CommitField(title: "Options", prompt: "max_fps=90 --stay-awake", text: $settings.tuning.extra, isMonospaced: true)
                }
            } footer: {
                if !bad.isEmpty {
                    Text("Left out: \(bad.formatted(.list(type: .and))). Domo sets some options itself, and others belong to scrcpy's own window.")
                        .foregroundStyle(.orange)
                }
                Text("With spaces between them, as key=value or the way scrcpy's own command has them. They win over the other pages.")
            }

            Section {
                Toggle(isOn: $settings.tuning.showsNumbers) {
                    Text("Numbers over the picture")
                    Text("Its size, rate and data, and how long this Mac takes to decode it.")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("What the server is asked for")
                        Spacer()
                        Picker("Kind of window", selection: $kind) {
                            Text("Screen").tag(MirrorSession.Kind.screen)
                            Text("App").tag(MirrorSession.Kind.app)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    CopyableCommand(command: request, lines: 8)
                }
            } header: {
                Text("Looking closer")
            } footer: {
                Text("This is scrcpy \(ScrcpyServer.version).")
            }

            Section {
                LabeledContent {
                    Button("Reset") {
                        settings.tuning = MirrorTuning()
                        settings.quality = .automatic
                    }
                    .disabled(settings.tuning == MirrorTuning() && settings.quality == .automatic)
                } label: {
                    Text("Everything about scrcpy")
                    Text("On all of these pages.")
                }
            }
        }
        .disabled(!settings.isEnabled)
    }

    private var request: String {
        var options = settings.options(isApp: kind == .app, over: currentRoute)
        if kind == .app { options.display = .window(width: 1080, height: 2400, dpi: settings.tuning.density.map { MirrorSession.dpi(pixelsPerPoint: $0, zoom: MirrorSettings.defaultZoom) } ?? 420) }
        return options.arguments.joined(separator: " ")
    }
}

// MARK: - Rows

/// A choice that may be left to Domo.
private struct OptionalRow<Value: Hashable>: View {
    let title: String
    var detail: String?
    @Binding var selection: Value?
    /// What Domo takes, if that's known.
    let usual: String?
    let choices: [Value]
    let name: (Value) -> String

    var body: some View {
        LabeledContent {
            Picker(title, selection: $selection) {
                Text(usual.map { "Automatic (\($0))" } ?? "Automatic").tag(Value?.none)
                Divider()
                ForEach(choices, id: \.self) { Text(name($0)).tag(Optional($0)) }
            }
            .fixedSize()
            .menuText()
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// A number with its unit, to type or to pick from a few usual ones.
private struct NumberRow: View {
    let title: String
    var detail: String?
    let unit: String
    @Binding var value: Double?
    /// What it is while nobody chose anything.
    let usual: String
    let range: ClosedRange<Double>
    let presets: [Double]
    /// For numbers that mean something else.
    var names: [Double: String] = [:]
    var automatic = "Automatic"

    var body: some View {
        LabeledContent {
            HStack(spacing: 5) {
                CommitField(title: title, prompt: usual, text: Binding(get: { value.map(name) ?? "" }, set: { value = number(in: $0) }), width: 92)
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .leading)
                Menu {
                    Button("\(automatic) (\(usual))") { value = nil }
                    Divider()
                    ForEach(presets, id: \.self) { preset in
                        Button(names[preset] ?? "\(Self.text(preset)) \(unit)") { value = preset }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 16, height: 20)
                        .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Usual values")
            }
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }

    static func text(_ number: Double) -> String { number.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }

    private func name(_ number: Double) -> String { names[number] ?? Self.text(number) }

    /// Nil for nothing, and for what isn't a number.
    private func number(in text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let named = names.first(where: { $0.value.localizedCaseInsensitiveCompare(text) == .orderedSame }) { return named.key }
        // With the point or comma of whatever country.
        guard let number = Double(text.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return min(max(number, range.lowerBound), range.upperBound)
    }
}

private struct TextRow: View {
    let title: String
    var detail: String?
    let prompt: String
    var isWrong = false
    @Binding var text: String

    var body: some View {
        LabeledContent {
            CommitField(title: title, prompt: prompt, text: $text, width: 190, isMonospaced: true)
        } label: {
            Text(title)
            if let detail { Text(detail).foregroundStyle(isWrong ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)) }
        }
    }
}

/// Text that counts once somebody is done with it. Half a number would start
/// every open window over.
private struct CommitField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var width: CGFloat?
    var isMonospaced = false
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft, prompt: Text(prompt))
            .font(isMonospaced ? Font.system(size: 11, design: .monospaced) : nil)
            .focused($isFocused)
            .compactField()
            .frame(width: width)
            .onSubmit(commit)
            .onChange(of: isFocused) { if !isFocused { commit() } }
            .onChange(of: text, initial: true) { draft = text }
            .onDisappear(perform: commit)
    }

    private func commit() {
        guard draft != text else { return }
        text = draft
        // What was made of it, which may not be what was typed.
        draft = text
    }
}

private extension Binding<Double> {
    /// For numbers whose usual value is zero.
    var orNil: Binding<Double?> { Binding<Double?>(get: { wrappedValue == 0 ? nil : wrappedValue }, set: { wrappedValue = $0 ?? 0 }) }
}
