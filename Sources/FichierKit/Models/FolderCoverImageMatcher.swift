//
//  FolderCoverImageMatcher.swift
//  FichierKit
//
//

import Foundation

/// Selects the best cover artwork image from sibling items in the folder where an audio file is nested.
public enum FolderCoverImageMatcher: Sendable {
    /// Ordered list of preferred cover artwork filename stems (case-insensitive).
    public static let preferredCoverStems: [String] = [
        "cover", "folder", "album", "front", "artwork", "thumb", "poster"
    ]

    /// Selects the highest-priority cover image candidate for `audioFileName` from `candidates`.
    ///
    /// Priority order:
    /// 1. Image whose filename stem matches the audio file's stem (e.g. `Track 01.jpg` for `Track 01.flac`).
    /// 2. Image whose filename stem matches one of `preferredCoverStems` in priority order.
    /// 3. First image in the folder sorted by localized standard filename order.
    public static func selectCoverItem(
        forAudioFileName audioFileName: String,
        from candidates: [MediaSourceItem]
    ) -> MediaSourceItem? {
        let imageCandidates = candidates
            .filter { item in
                guard item.type == .image else { return false }
                let ext = (item.name as NSString).pathExtension
                return SupportedMediaTypes.isImage(extension: ext)
            }
            .sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }

        guard !imageCandidates.isEmpty else {
            return nil
        }

        let candidatesWithStems = imageCandidates.map { item in
            (item: item, stem: normalizedStem(for: item.name))
        }

        let audioStem = normalizedStem(for: audioFileName)
        if !audioStem.isEmpty,
           let stemMatch = candidatesWithStems.first(where: { $0.stem == audioStem }) {
            return stemMatch.item
        }

        for preferredStem in preferredCoverStems {
            if let preferredMatch = candidatesWithStems.first(where: { $0.stem == preferredStem }) {
                return preferredMatch.item
            }
        }

        return imageCandidates.first
    }

    private static func normalizedStem(for fileName: String) -> String {
        let baseName = (fileName as NSString).lastPathComponent
        if baseName.hasPrefix("."), !baseName.dropFirst().contains(".") {
            return ""
        }
        return (baseName as NSString).deletingPathExtension.lowercased()
    }
}
