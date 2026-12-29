//
//  DemoScreens.swift
//  DomoTests
//
//  Made-up Android screens, as the pictures in snapshots of phone windows.
//

import AppKit
import CoreVideo
import SwiftUI
@testable import Domo

@MainActor
enum DemoScreens {
    static func home(_ link: PhoneLink, width: Int = 1080, height: Int = 2400) -> CVPixelBuffer? {
        picture(HomeScreen(catalog: MirrorCenter.shared.catalog(for: link)), width: width, height: height, scale: 2.625)
    }

    static func notes(width: Int, height: Int) -> CVPixelBuffer? { picture(NotesScreen(), width: width, height: height, scale: 2) }
    static func music(width: Int, height: Int) -> CVPixelBuffer? { picture(MusicScreen(), width: width, height: height, scale: 2) }

    /// Behind windows in pictures for people to like.
    struct CalmWallpaper: View {
        /// A colour, where its middle is, and how large it is.
        private static let spots: [(color: Color, x: CGFloat, y: CGFloat, size: CGFloat)] = [
            (.cyan, 0.12, 0.78, 420), (.purple, 0.84, 0.18, 380), (.orange, 0.70, 0.92, 460),
        ]

        var body: some View {
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.36), Color(red: 0.33, green: 0.27, blue: 0.58), Color(red: 0.86, green: 0.50, blue: 0.49)],
                                   startPoint: .top, endPoint: .bottomTrailing)
                    ForEach(Array(Self.spots.enumerated()), id: \.offset) { _, spot in
                        Circle()
                            .fill(spot.color.opacity(0.45))
                            .frame(width: spot.size)
                            .position(x: size.width * spot.x, y: size.height * spot.y)
                            .blur(radius: 70)
                    }
                }
            }
        }
    }

    /// Behind windows that let something through, to see how much.
    struct Wallpaper: View {
        var body: some View {
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.20), Color(red: 0.90, green: 0.24, blue: 0.35), Color(red: 0.16, green: 0.32, blue: 0.78)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    ForEach(0..<9, id: \.self) { index in
                        Circle()
                            .fill([Color.yellow, .teal, .pink, .white, .indigo][index % 5].opacity(0.75))
                            .frame(width: 90 + CGFloat(index * 23 % 140))
                            .position(x: size.width * CGFloat((index * 37 + 9) % 100) / 100, y: size.height * CGFloat((index * 59 + 14) % 100) / 100)
                    }
                }
            }
        }
    }

    private static func picture<V: View>(_ view: V, width: Int, height: Int, scale: CGFloat) -> CVPixelBuffer? {
        let renderer = ImageRenderer(content: view.frame(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
            .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}

private struct StatusBar: View {
    var body: some View {
        HStack(spacing: 5) {
            Text("9:41").font(.system(size: 14, weight: .semibold))
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "cellularbars")
            Image(systemName: "battery.75percent")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 24)
        .frame(height: 40)
    }
}

private struct HomeScreen: View {
    let catalog: AppCatalog

    private func icon(_ name: String) -> some View {
        AppIcon(app: MirrorDemo.app(name), catalog: catalog, size: 58)
    }

    var body: some View {
        VStack(spacing: 0) {
            StatusBar()
            VStack(alignment: .leading, spacing: 4) {
                Text("9:41").font(.system(size: 78, weight: .light, design: .rounded))
                Text("Friday, 25 December").font(.system(size: 17))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 44)
            Spacer()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 22) {
                ForEach(["Maps", "Gallery", "Calendar", "Notes", "Weather", "Music", "Files", "Store"], id: \.self) { name in
                    VStack(spacing: 5) {
                        icon(name)
                        Text(name).font(.system(size: 12))
                    }
                }
            }
            .padding(.horizontal, 18)
            HStack {
                ForEach(["Phone", "Messages", "Browser", "Camera"], id: \.self) { icon($0).frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 18)
            .padding(.top, 34)
            HStack {
                Image(systemName: "magnifyingglass")
                Text("Search")
                Spacer()
                Image(systemName: "mic")
            }
            .font(.system(size: 16))
            .padding(.horizontal, 18)
            .frame(height: 50)
            .background(.white.opacity(0.22), in: .capsule)
            .padding(.horizontal, 22)
            .padding(.vertical, 22)
            Capsule().frame(width: 110, height: 4).padding(.bottom, 9)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.36), Color(red: 0.42, green: 0.24, blue: 0.52), Color(red: 0.93, green: 0.55, blue: 0.42)],
                                   startPoint: .top, endPoint: .bottom))
    }
}

private struct NotesScreen: View {
    private let notes: [(String, String, Color)] = [
        ("Packing list", "Charger, passport, headphones, rain jacket, the good camera", .yellow),
        ("Ideas for the flat", "Shelf over the desk. Warmer light in the hallway. Plants that survive me.", .green),
        ("Bread", "500 g flour, 350 g water, 10 g salt, 2 g yeast. Overnight in the fridge.", .orange),
        ("Books to read", "The Left Hand of Darkness, Piranesi, A Psalm for the Wild-Built", .blue),
        ("Trail run", "Start at the north gate, 11 km, water at the second bridge.", .pink),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Notes").font(.system(size: 30, weight: .semibold))
                Spacer()
                Image(systemName: "magnifyingglass").font(.system(size: 19))
            }
            .padding(.top, 20)
            .padding(.bottom, 6)
            ForEach(notes, id: \.0) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.0).font(.system(size: 16, weight: .semibold))
                    Text(note.1).font(.system(size: 14)).foregroundStyle(.black.opacity(0.65))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(note.2.opacity(0.2), in: .rect(cornerRadius: 16))
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Color(red: 0.25, green: 0.35, blue: 0.75), in: .rect(cornerRadius: 16))
            }
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 18)
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.98, green: 0.97, blue: 1))
    }
}

private struct MusicScreen: View {
    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 20)
                .fill(AngularGradient(colors: [.purple, .pink, .orange, .indigo, .purple], center: .center))
                .aspectRatio(1, contentMode: .fit)
                .overlay { Image(systemName: "music.note").font(.system(size: 80, weight: .thin)) }
            VStack(spacing: 4) {
                Text("Low Tide").font(.system(size: 24, weight: .semibold))
                Text("The Harbour Lights").font(.system(size: 16)).opacity(0.65)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white).frame(width: 130)
            }
            .frame(height: 4)
            HStack(spacing: 44) {
                Image(systemName: "backward.fill").font(.system(size: 26))
                Image(systemName: "pause.circle.fill").font(.system(size: 64))
                Image(systemName: "forward.fill").font(.system(size: 26))
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(red: 0.22, green: 0.10, blue: 0.28), .black], startPoint: .top, endPoint: .bottom))
    }
}
