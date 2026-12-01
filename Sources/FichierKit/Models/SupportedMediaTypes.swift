//
//  SupportedMediaTypes.swift
//  FichierKit
//
//

import Foundation
import UniformTypeIdentifiers

/// Centralized file extension registry and MIME type classification utility.
public enum SupportedMediaTypes: Sendable {
    /// Recognized raster, vector, animated, and camera RAW image file extensions (lowercase).
    public static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "jif", "jfif",
        "png", "heic", "heif", "webp", "avif",
        "gif", "tiff", "tif", "bmp", "ico",
        "jp2", "j2k", "jpf", "jpx",
        "cr2", "cr3", "nef", "arw", "dng", "orf", "rw2", "pef", "raf"
    ]

    /// Native video file extensions supported by AVFoundation hardware acceleration.
    public static let nativeVideoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp"
    ]

    /// Extended video container and codec extensions decoded via VLCKit / LibVLC.
    public static let extendedVideoExtensions: Set<String> = [
        "mkv", "avi", "webm", "flv", "f4v", "wmv", "asf",
        "ts", "m2ts", "mts", "m2v", "mpg", "mpeg", "vob",
        "ogv", "rm", "mxf", "wtv", "hevc", "mjpeg"
    ]

    /// Unified union set of all recognized video file extensions.
    public static let videoExtensions: Set<String> = nativeVideoExtensions.union(extendedVideoExtensions)

    /// Document file extensions supported on non-tvOS platforms (PDFKit).
    public static let documentExtensions: Set<String> = {
        #if os(tvOS)
        return []
        #else
        return ["pdf"]
        #endif
    }()

    /// Unified union set of all supported media file extensions.
    public static let allExtensions: Set<String> = imageExtensions.union(videoExtensions).union(documentExtensions)

    /// Returns `true` if the extension represents a supported image, video, or document file.
    public static func isSupported(extension ext: String) -> Bool {
        allExtensions.contains(ext.lowercased())
    }

    /// Returns `true` if the extension represents any video format.
    public static func isVideo(extension ext: String) -> Bool {
        videoExtensions.contains(ext.lowercased())
    }

    /// Returns `true` if the extension is natively decoded by AVFoundation.
    public static func isNativeVideo(extension ext: String) -> Bool {
        nativeVideoExtensions.contains(ext.lowercased())
    }

    /// Returns `true` if the extension requires VLCKit / extended demuxing.
    public static func isExtendedVideo(extension ext: String) -> Bool {
        extendedVideoExtensions.contains(ext.lowercased())
    }

    /// Returns `true` if the extension represents an image format.
    public static func isImage(extension ext: String) -> Bool {
        imageExtensions.contains(ext.lowercased())
    }

    /// Returns `true` if the extension represents a document format (PDF).
    public static func isDocument(extension ext: String) -> Bool {
        let cleaned = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        return documentExtensions.contains(cleaned)
    }

    /// Returns `true` if the extension represents a PDF document on supported platforms.
    public static func isPDF(extension ext: String) -> Bool {
        #if os(tvOS)
        return false
        #else
        let cleaned = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        return cleaned == "pdf"
        #endif
    }

    /// Returns `true` if the extension represents a GIF image.
    public static func isGIF(extension ext: String) -> Bool {
        ext.lowercased() == "gif"
    }

    private static let mimeTypesByExtension: [String: String] = [
        "mkv": "video/x-matroska",
        "webm": "video/webm",
        "avi": "video/x-msvideo",
        "mp4": "video/mp4",
        "mov": "video/quicktime",
        "m4v": "video/x-m4v",
        "3gp": "video/3gpp",
        "flv": "video/x-flv",
        "f4v": "video/x-flv",
        "wmv": "video/x-ms-wmv",
        "asf": "video/x-ms-wmv",
        "ts": "video/mp2t",
        "m2ts": "video/mp2t",
        "mts": "video/mp2t",
        "mpg": "video/mpeg",
        "mpeg": "video/mpeg",
        "m2v": "video/mpeg",
        "vob": "video/mpeg",
        "ogv": "video/ogg",
        "rm": "application/vnd.rn-realmedia",
        "mxf": "application/mxf",
        "pdf": "application/pdf"
    ]

    /// Resolves the MIME content-type string for a given file extension.
    public static func mimeType(for ext: String) -> String {
        let normalized = ext.trimmingCharacters(in: .punctuationCharacters).lowercased()
        if let mapped = mimeTypesByExtension[normalized] {
            return mapped
        }
        if let utType = UTType(filenameExtension: normalized), let mime = utType.preferredMIMEType {
            return mime
        }
        return "video/x-matroska"
    }
}
