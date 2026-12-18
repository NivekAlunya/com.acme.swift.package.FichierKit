//
//  MediaFormatStyle.swift
//  FichierKit
//
//  Created by Kevin Launay on 19/11/2026.
//

import SwiftUI

/// Visual styling, format labels, and accent colors for media items and file extensions.
public enum MediaFormatStyle: Sendable {

    /// Resolves format badge label, accent color, and SF Symbol pictogram name for arbitrary media attributes.
    public static func formatInfo(
        name: String,
        type: MediaItemType,
        isPDF: Bool = false,
        isGIF: Bool = false,
        photoSubtype: PhotoSubtype? = nil,
        folderCount: Int = 0
    ) -> (label: String, color: Color, pictogramName: String) {
        if type == .folder {
            let label = folderCount > 0 ? "\(folderCount)" : "FOLDER"
            return (label: label, color: Color(white: 0.35), pictogramName: "folder.fill")
        }
        if isPDF {
            return ("PDF", Color(red: 0.90, green: 0.25, blue: 0.25), "doc.text.fill")
        }
        if isGIF {
            return ("GIF", Color.orange, PhotoSubtype.animated.badgeSymbolName)
        }

        let rawExt = (name as NSString).pathExtension.trimmingCharacters(in: .punctuationCharacters)
        let lowerExt = rawExt.lowercased()

        if type == .video {
            let label = rawExt.isEmpty ? "VIDEO" : rawExt.uppercased()
            let color = videoColor(forExtension: lowerExt)
            return (label, color, "play.fill")
        }

        if type == .audio {
            let label = rawExt.isEmpty ? "AUDIO" : rawExt.uppercased()
            let color = audioColor(forExtension: lowerExt)
            return (label, color, "music.note")
        }

        let resolvedSubtype = photoSubtype ?? PhotoSubtype.from(extension: lowerExt)
        let label = resolvedSubtype.badgeLabel ?? (rawExt.isEmpty ? "PHOTO" : rawExt.uppercased())
        let color = photoColor(forExtension: lowerExt, subtype: resolvedSubtype)
        return (label, color, resolvedSubtype.badgeSymbolName)
    }

    /// Resolves format badge label, accent color, and SF Symbol pictogram name for a `MediaSourceItem`.
    public static func formatInfo(for item: MediaSourceItem) -> (label: String, color: Color, pictogramName: String) {
        let ext = (item.name as NSString).pathExtension.lowercased()
        let isPDF = ext == "pdf"
        let isGIF = ext == "gif"
        return formatInfo(
            name: item.name,
            type: item.type,
            isPDF: isPDF,
            isGIF: isGIF,
            photoSubtype: item.photoSubtype,
            folderCount: item.size > 0 ? Int(item.size) : 0
        )
    }

    /// Returns the SF Symbol name describing the item's media format type.
    public static func pictogramName(for item: MediaSourceItem) -> String {
        formatInfo(for: item).pictogramName
    }

    /// Formats the item's type or file extension into an uppercase badge string.
    public static func label(for item: MediaSourceItem) -> String {
        formatInfo(for: item).label
    }

    /// Returns a distinctive format accent color matching the design system.
    public static func color(for item: MediaSourceItem) -> Color {
        formatInfo(for: item).color
    }

    private static let videoColorsByExtension: [String: Color] = [
        "mp4": .blue,
        "mov": .cyan,
        "m4v": .indigo,
        "mkv": Color(red: 0.58, green: 0.28, blue: 0.88),
        "avi": .orange,
        "webm": Color(red: 0.16, green: 0.68, blue: 0.38),
        "flv": Color(red: 0.90, green: 0.25, blue: 0.25),
        "f4v": Color(red: 0.90, green: 0.25, blue: 0.25),
        "wmv": Color(red: 0.94, green: 0.62, blue: 0.12),
        "asf": Color(red: 0.94, green: 0.62, blue: 0.12),
        "ts": .mint,
        "m2ts": .mint,
        "mts": .mint,
        "ogv": Color(red: 0.20, green: 0.70, blue: 0.50),
        "3gp": .teal
    ]

    private static let subtypeColors: [PhotoSubtype: Color] = [
        .livePhoto: Color.yellow.opacity(0.9),
        .hdr: .purple,
        .panorama: .indigo,
        .portrait: .pink,
        .screenshot: .mint,
        .raw: Color(red: 0.58, green: 0.28, blue: 0.88),
        .animated: .orange
    ]

    private static let photoColorsByExtension: [String: Color] = [
        "png": .teal,
        "jpg": .green,
        "jpeg": .green,
        "jpe": .green,
        "jfif": .green,
        "heic": .cyan,
        "heif": .cyan,
        "webp": .blue,
        "avif": .blue,
        "gif": .orange,
        "pdf": Color(red: 0.90, green: 0.25, blue: 0.25),
        "dng": Color(red: 0.58, green: 0.28, blue: 0.88),
        "cr2": Color(red: 0.58, green: 0.28, blue: 0.88),
        "cr3": Color(red: 0.58, green: 0.28, blue: 0.88),
        "nef": Color(red: 0.58, green: 0.28, blue: 0.88),
        "arw": Color(red: 0.58, green: 0.28, blue: 0.88),
        "raw": Color(red: 0.58, green: 0.28, blue: 0.88),
        "orf": Color(red: 0.58, green: 0.28, blue: 0.88),
        "rw2": Color(red: 0.58, green: 0.28, blue: 0.88),
        "tif": .indigo,
        "tiff": .indigo
    ]

    private static let audioColorsByExtension: [String: Color] = [
        "mp3": .pink,
        "m4a": .pink,
        "aac": .pink,
        "flac": .teal,
        "alac": .teal,
        "wav": .indigo,
        "aiff": .indigo,
        "aif": .indigo,
        "caf": .indigo,
        "ogg": .orange,
        "oga": .orange,
        "opus": .orange,
        "wma": .purple,
        "mka": .purple,
        "dsf": .mint,
        "dff": .mint
    ]

    /// Returns the accent color for a video extension.
    public static func videoColor(forExtension ext: String) -> Color {
        let normalized = ext.trimmingCharacters(in: .punctuationCharacters).lowercased()
        return videoColorsByExtension[normalized] ?? Color(white: 0.30)
    }

    /// Returns the accent color for an audio extension.
    public static func audioColor(forExtension ext: String) -> Color {
        let normalized = ext.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        return audioColorsByExtension[normalized] ?? .pink
    }

    /// Returns the accent color for a photo or document extension, factoring in `PhotoSubtype`.
    public static func photoColor(forExtension ext: String, subtype: PhotoSubtype = .standard) -> Color {
        if let subtypeColor = subtypeColors[subtype] {
            return subtypeColor
        }
        let normalized = ext.trimmingCharacters(in: .punctuationCharacters).lowercased()
        return photoColorsByExtension[normalized] ?? Color(white: 0.30)
    }
}
