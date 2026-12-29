//
//  ScrcpyOptions.swift
//  Domo
//
//  What one scrcpy server should capture, as the key=value list it takes.
//

import Foundation

nonisolated struct ScrcpyOptions: Equatable, Sendable {
    nonisolated struct Video: Equatable, Sendable {
        var codec = VideoCodec.h264
        /// Longest side in pixels; 0 keeps the phone's own size.
        var maxSize = 0
        /// 0 for as many as there are.
        var maxFPS = 60
        var bitRate = 8_000_000

        /// By name, instead of the phone's first choice for the codec.
        var encoder: String?
        /// For Android's encoder, as "key:type=value,…".
        var encoderOptions = ""
        /// What the sides are multiples of.
        var alignment: Int?
        var ignoresLimits = false
        /// Fails instead of trying a smaller picture.
        var insistsOnSize = false
        /// "90", or "@" and "@90" to stay that way.
        var orientation: String?
        /// "width:height:x:y"
        var crop: String?
        /// Degrees clockwise.
        var angle = 0.0
    }

    nonisolated struct Sound: Equatable, Sendable {
        /// Uncompressed on a fast link, AAC on a slow one.
        var codec = AudioCodec.raw
        /// Keeps playing on the phone too. Needs Android 13.
        var alsoOnPhone = false
        var source = SoundSource.playback
        /// Nil for the server's own.
        var bitRate: Int?
        var encoder = ""
        var encoderOptions = ""
    }

    nonisolated struct Camera: Equatable, Sendable {
        var isFront = false
        /// Width to height, as the sensor has them.
        var shape = "4:3"
        var isLit = false
        var zoom = 1.0
    }

    nonisolated enum Display: Equatable, Sendable {
        /// The phone's own screen.
        case phone
        /// A display of its own for an app, which follows the window's size.
        case window(width: Int, height: Int, dpi: Int)
        /// No display but what the phone's camera sees.
        case camera(Camera)
    }

    var video: Video? = Video()
    var sound: Sound?
    var display = Display.phone

    /// Turns the phone's screen on at the start.
    var wakesPhone = false
    /// Keeps the captured display from dozing off.
    var staysActive = true
    /// Seconds without a touch before the phone's screen goes off, meanwhile.
    var screenTimeout: Int?
    /// Marks where fingers touch the phone.
    var showsTouches = false
    /// Turns the phone's screen off at the end.
    var turnsOffAfterwards = false
    var keyboardPlace = PhoneKeyboardPlace.hidden
    /// Android's status and navigation bars in an app window.
    var showsSystemBars = false
    /// Puts back what it changed when it ends, such as a screen that was off.
    var cleansUp = true
    /// Whatever else somebody asked for. The last one of a kind counts.
    var extra: [String] = []

    var arguments: [String] {
        var list = [
            "log_level=info", "tunnel_forward=true", "send_dummy_byte=false", "send_device_meta=false",
            // KDE Connect already keeps the two clipboards in step.
            "clipboard_autosync=false",
            "keep_active=\(staysActive)",
        ]
        if !cleansUp { list.append("cleanup=false") }
        if let video { list += Self.options(for: video) } else { list.append("video=false") }
        if let sound { list += Self.options(for: sound) } else { list.append("audio=false") }
        switch display {
        case .phone:
            list += ["display_id=0", "power_on=\(wakesPhone)"]
            if let screenTimeout { list.append("screen_off_timeout=\(screenTimeout * 1000)") }
            if showsTouches { list.append("show_touches=true") }
            if turnsOffAfterwards { list.append("power_off_on_close=true") }
        case .window(let width, let height, let dpi):
            list += ["new_display=\(width)x\(height)/\(dpi)", "flex_display=true", "vd_system_decorations=\(showsSystemBars)",
                     // When the connection drops, the app waits on the phone
                     // instead of being closed, and comes back as it was.
                     "vd_destroy_content=false", "vd_name=Domo",
                     "display_ime_policy=\(keyboardPlace.rawValue)"]
        case .camera(let camera):
            list += ["video_source=camera", "camera_facing=\(camera.isFront ? "front" : "back")", "camera_ar=\(camera.shape)"]
            if camera.isLit { list.append("camera_torch=true") }
            if camera.zoom != 1 { list.append("camera_zoom=\(String(format: "%.3f", camera.zoom))") }
        }
        return list + extra
    }

    private static func options(for video: Video) -> [String] {
        var list = ["video_codec=\(video.codec.rawValue)", "video_bit_rate=\(video.bitRate)"]
        if video.maxFPS > 0 { list.append("max_fps=\(video.maxFPS)") }
        if video.maxSize > 0 { list.append("max_size=\(video.maxSize)") }
        if let encoder = video.encoder { list.append("video_encoder=\(encoder)") }
        if !video.encoderOptions.isEmpty { list.append("video_codec_options=\(video.encoderOptions)") }
        if let alignment = video.alignment { list.append("min_size_alignment=\(alignment)") }
        if video.ignoresLimits { list.append("ignore_video_encoder_constraints=true") }
        if video.insistsOnSize { list.append("downsize_on_error=false") }
        if let crop = video.crop { list.append("crop=\(crop)") }
        if let orientation = video.orientation { list.append("capture_orientation=\(orientation)") }
        if video.angle != 0 { list.append("angle=\(video.angle)") }
        return list
    }

    private static func options(for sound: Sound) -> [String] {
        var list = ["audio_codec=\(sound.codec.rawValue)", "audio_source=\(sound.source.rawValue)"]
        if sound.alsoOnPhone, sound.source.canDouble { list.append("audio_dup=true") }
        if sound.codec != .raw {
            if let bitRate = sound.bitRate { list.append("audio_bit_rate=\(bitRate)") }
            if !sound.encoder.isEmpty { list.append("audio_encoder=\(sound.encoder)") }
            if !sound.encoderOptions.isEmpty { list.append("audio_codec_options=\(sound.encoderOptions)") }
        }
        return list
    }
}

/// What Domo would choose, with everything that was chosen in Settings put
/// over it.
nonisolated extension MirrorTuning {
    func video(_ usual: ScrcpyOptions.Video, isApp: Bool) -> ScrcpyOptions.Video {
        var video = usual
        video.codec = encoder?.codec ?? codec ?? usual.codec
        video.encoder = encoder?.name
        if let bitRate { video.bitRate = Int((bitRate * 1_000_000).rounded()) }
        if let frameRate { video.maxFPS = Int(frameRate.rounded()) }
        if let longestSide { video.maxSize = Int(longestSide.rounded()) }
        // An app's display is as large as its window, not scaled down.
        if isApp { video.maxSize = 0 }
        video.encoderOptions = encoderOptions.filter { !$0.isWhitespace }
        video.alignment = alignment
        video.ignoresLimits = ignoresEncoderLimits
        video.insistsOnSize = insistsOnSize
        if !isApp {
            video.orientation = orientation.option(isLocked: locksOrientation)
            video.crop = checkedCrop
            video.angle = angle
        }
        return video
    }

    /// For the phone's screen; an app's window has a display of its own.
    func apply(to options: inout ScrcpyOptions, isApp: Bool) {
        if isApp {
            options.keyboardPlace = keyboardPlace
            options.showsSystemBars = showsSystemBars
        } else {
            options.wakesPhone = wakesPhone
            options.staysActive = keepsAwake
            options.screenTimeout = keepsAwake ? nil : screenTimeout.map { Int($0.rounded()) }
            options.showsTouches = showsTouches
            options.turnsOffAfterwards = turnsOffAfterwards
        }
        options.extra = extraArguments(forSound: false)
    }

    func sound(isSlow: Bool, alsoOnPhone: Bool) -> ScrcpyOptions.Sound {
        .init(codec: soundCodec ?? (isSlow ? .aac : .raw), alsoOnPhone: alsoOnPhone, source: soundSource,
              bitRate: soundBitRate.map { Int(($0 * 1000).rounded()) }, encoder: soundEncoder.filter { !$0.isWhitespace },
              encoderOptions: soundEncoderOptions.filter { !$0.isWhitespace })
    }
}
