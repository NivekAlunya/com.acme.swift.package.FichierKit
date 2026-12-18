//
//  FolderCoverImageMatcherTests.swift
//  FichierKitTests
//
//

import Foundation
import Testing
import FichierKit

@Suite("FolderCoverImageMatcher Tests")
struct FolderCoverImageMatcherTests {
    @Test("Exact stem match takes highest priority (case-insensitive)")
    func testExactStemMatch() {
        let candidates = [
            MediaSourceItem(id: "1", name: "cover.jpg", path: "Album/cover.jpg", type: .image),
            MediaSourceItem(id: "2", name: "track 01.PNG", path: "Album/track 01.PNG", type: .image),
            MediaSourceItem(id: "3", name: "aaa.jpg", path: "Album/aaa.jpg", type: .image)
        ]

        let selected = FolderCoverImageMatcher.selectCoverItem(
            forAudioFileName: "Track 01.flac",
            from: candidates
        )
        #expect(selected?.id == "2")
    }

    @Test("Normalizes path-prefixed audio filenames and ignores dotfile-only stems")
    func testPathPrefixAndDotfileEdgeCases() {
        let candidates = [
            MediaSourceItem(id: "1", name: "cover.jpg", path: "Album/cover.jpg", type: .image),
            MediaSourceItem(id: "2", name: "Track 02.jpg", path: "Album/Track 02.jpg", type: .image),
            MediaSourceItem(id: "3", name: ".flac.jpg", path: "Album/.flac.jpg", type: .image)
        ]

        let pathPrefixed = FolderCoverImageMatcher.selectCoverItem(
            forAudioFileName: "Artist/Album/Track 02.mp3",
            from: candidates
        )
        #expect(pathPrefixed?.id == "2")

        let dotfile = FolderCoverImageMatcher.selectCoverItem(
            forAudioFileName: ".flac",
            from: candidates
        )
        #expect(dotfile?.id == "1")
    }

    @Test("Matches preferred cover stems in priority order")
    func testPreferredCoverStemPriority() {
        let candidates = [
            MediaSourceItem(id: "1", name: "poster.jpg", path: "Album/poster.jpg", type: .image),
            MediaSourceItem(id: "2", name: "folder.png", path: "Album/folder.png", type: .image),
            MediaSourceItem(id: "3", name: "cover.jpg", path: "Album/cover.jpg", type: .image),
            MediaSourceItem(id: "4", name: "00_first.jpg", path: "Album/00_first.jpg", type: .image)
        ]

        let selected = FolderCoverImageMatcher.selectCoverItem(
            forAudioFileName: "01 - Intro.mp3",
            from: candidates
        )
        #expect(selected?.id == "3")
    }

    @Test("Falls back to localized alphabetical first image and filters non-images")
    func testAlphabeticalFallbackAndNonImageFiltering() {
        let candidates = [
            MediaSourceItem(id: "1", name: "01 - Intro.mp3", path: "Album/01 - Intro.mp3", type: .audio),
            MediaSourceItem(id: "2", name: "scan_10.jpg", path: "Album/scan_10.jpg", type: .image),
            MediaSourceItem(id: "3", name: "scan_2.png", path: "Album/scan_2.png", type: .image),
            MediaSourceItem(id: "4", name: "aaa.pdf", path: "Album/aaa.pdf", type: .document)
        ]

        let selected = FolderCoverImageMatcher.selectCoverItem(
            forAudioFileName: "01 - Intro.mp3",
            from: candidates
        )
        #expect(selected?.id == "3")
    }

    @Test("Returns nil when candidate list is empty or has no images")
    func testEmptyOrNoImageCandidates() {
        #expect(FolderCoverImageMatcher.selectCoverItem(forAudioFileName: "song.mp3", from: []) == nil)

        let nonImages = [
            MediaSourceItem(id: "1", name: "song.mp3", path: "song.mp3", type: .audio),
            MediaSourceItem(id: "2", name: "notes.pdf", path: "notes.pdf", type: .document)
        ]
        #expect(FolderCoverImageMatcher.selectCoverItem(forAudioFileName: "song.mp3", from: nonImages) == nil)
    }
}
