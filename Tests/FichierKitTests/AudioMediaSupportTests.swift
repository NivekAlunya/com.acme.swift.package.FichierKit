//
//  AudioMediaSupportTests.swift
//  FichierKitTests
//
//

import Foundation
import SwiftUI
import Testing
import FichierKit

@Suite("Audio Media Support Tests")
struct AudioMediaSupportTests {
    @Test("Recognizes native and extended audio extensions with dot/whitespace normalization")
    func testAudioExtensionClassification() {
        for ext in SupportedMediaTypes.nativeAudioExtensions {
            #expect(SupportedMediaTypes.isAudio(extension: ext))
            #expect(SupportedMediaTypes.isNativeAudio(extension: ext))
            #expect(!SupportedMediaTypes.isExtendedAudio(extension: ext))
            #expect(SupportedMediaTypes.isSupported(extension: ext))
            #expect(MediaItemType.from(extension: ext) == .audio)
        }

        for ext in SupportedMediaTypes.extendedAudioExtensions {
            #expect(SupportedMediaTypes.isAudio(extension: ext))
            #expect(SupportedMediaTypes.isExtendedAudio(extension: ext))
            #expect(!SupportedMediaTypes.isNativeAudio(extension: ext))
            #expect(SupportedMediaTypes.isSupported(extension: ext))
            #expect(MediaItemType.from(extension: ext) == .audio)
        }

        #expect(SupportedMediaTypes.isAudio(extension: " .FLAC \n"))
        #expect(SupportedMediaTypes.isNativeAudio(extension: ".MP3 "))
        #expect(SupportedMediaTypes.isExtendedAudio(extension: " .OPUS\t"))
    }

    @Test("Resolves MIME types for all audio extensions")
    func testAudioMimeTypes() {
        let expectedSamples: [String: String] = [
            "mp3": "audio/mpeg",
            "flac": "audio/flac",
            "opus": "audio/opus",
            "mod": "audio/x-mod",
            "xm": "audio/x-xm",
            "it": "audio/x-it",
            "s3m": "audio/x-s3m",
            "ra": "audio/vnd.rn-realaudio",
            "tta": "audio/x-tta"
        ]
        for (ext, expectedMime) in expectedSamples {
            #expect(SupportedMediaTypes.mimeType(for: ext) == expectedMime)
        }

        for ext in SupportedMediaTypes.audioExtensions {
            let mime = SupportedMediaTypes.mimeType(for: ext)
            #expect(!mime.isEmpty)
            #expect(mime != "application/octet-stream", "Missing MIME mapping for \(ext)")
        }
    }

    @Test("Sorts audio kind rank between video and documents")
    func testSortComparatorKindRank() {
        let image = MediaSourceItem(id: "1", name: "photo.jpg", path: "photo.jpg", type: .image)
        let video = MediaSourceItem(id: "2", name: "movie.mp4", path: "movie.mp4", type: .video)
        let audio = MediaSourceItem(id: "3", name: "song.flac", path: "song.flac", type: .audio)
        #if !os(tvOS)
        let document = MediaSourceItem(id: "4", name: "notes.pdf", path: "notes.pdf", type: .document)
        let sorted = [document, audio, video, image].sorted {
            MediaSourceItemSortComparator.areInIncreasingOrder($0, $1, sortBy: .kind, order: .ascending)
        }
        #expect(sorted.map(\.id) == ["1", "2", "3", "4"])
        #else
        let sorted = [audio, video, image].sorted {
            MediaSourceItemSortComparator.areInIncreasingOrder($0, $1, sortBy: .kind, order: .ascending)
        }
        #expect(sorted.map(\.id) == ["1", "2", "3"])
        #endif
    }

    @Test("Formats audio badge style and color with whitespace trimming and fallback")
    func testAudioFormatStyle() {
        let flacInfo = MediaFormatStyle.formatInfo(name: "Track 01.flac", type: .audio)
        #expect(flacInfo.label == "FLAC")
        #expect(flacInfo.pictogramName == "music.note")
        #expect(flacInfo.color == .teal)

        let unknownInfo = MediaFormatStyle.formatInfo(name: "audiofile", type: .audio)
        #expect(unknownInfo.label == "AUDIO")
        #expect(unknownInfo.pictogramName == "music.note")
        #expect(unknownInfo.color == .pink)

        #expect(MediaFormatStyle.audioColor(forExtension: " .FLAC ") == .teal)
        #expect(MediaFormatStyle.audioColor(forExtension: "unknown") == .pink)
    }
}
