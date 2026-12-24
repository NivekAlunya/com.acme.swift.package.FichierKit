//
//  TVVLCPlayerEngine+TracksAndChapters.swift
//  FichierKit
//

import Foundation
#if canImport(VLCKit)
import VLCKit

extension TVVLCPlayerEngine {
    func refreshTracks() {
        let vlcAudioTracks = mediaPlayer.audioTracks
        var nextAudioTracks: [PlayerAudioTrack] = []
        var nextAudioMap: [String: VLCMediaPlayer.Track] = [:]
        var nextSelectedAudio: PlayerAudioTrack?

        for (idx, vlcTrack) in vlcAudioTracks.enumerated() {
            let rawName = vlcTrack.trackName.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawDesc = (vlcTrack.trackDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title: String
            if !rawName.isEmpty {
                title = rawName
            } else if !rawDesc.isEmpty {
                title = rawDesc
            } else {
                title = String(localized: .playerFallbackAudioTrack(idx + 1))
            }
            let trackID = vlcTrack.trackId.isEmpty ? "vlc_audio_\(idx)" : vlcTrack.trackId
            let track = PlayerAudioTrack(id: trackID, title: title, languageCode: vlcTrack.language)
            nextAudioTracks.append(track)
            nextAudioMap[trackID] = vlcTrack
            if vlcTrack.isSelected && nextSelectedAudio == nil {
                nextSelectedAudio = track
            }
        }

        let vlcTextTracks = mediaPlayer.textTracks
        var nextSubtitleTracks: [PlayerSubtitleTrack] = []
        var nextSubtitleMap: [String: VLCMediaPlayer.Track] = [:]
        var nextSelectedSubtitle: PlayerSubtitleTrack?

        for (idx, vlcTrack) in vlcTextTracks.enumerated() {
            let rawName = vlcTrack.trackName.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawDesc = (vlcTrack.trackDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title: String
            if !rawName.isEmpty {
                title = rawName
            } else if !rawDesc.isEmpty {
                title = rawDesc
            } else {
                title = String(localized: .playerFallbackSubtitleTrack(idx + 1))
            }
            let trackID = vlcTrack.trackId.isEmpty ? "vlc_sub_\(idx)" : vlcTrack.trackId
            let track = PlayerSubtitleTrack(id: trackID, title: title, languageCode: vlcTrack.language)
            nextSubtitleTracks.append(track)
            nextSubtitleMap[trackID] = vlcTrack
            if vlcTrack.isSelected && nextSelectedSubtitle == nil {
                nextSelectedSubtitle = track
            }
        }

        lastKnownAudioTrackCount = vlcAudioTracks.count
        lastKnownSubtitleTrackCount = vlcTextTracks.count

        availableAudioTracks = nextAudioTracks
        audioTrackByID = nextAudioMap
        selectedAudioTrack = nextSelectedAudio

        availableSubtitleTracks = nextSubtitleTracks
        subtitleTrackByID = nextSubtitleMap
        selectedSubtitleTrack = nextSelectedSubtitle

        onTracksChanged?()
    }

    func refreshChaptersIfNeeded() {
        let titleCount = mediaPlayer.numberOfTitles
        guard titleCount > 0 else {
            if !availableChapters.isEmpty {
                lastKnownChapterSignature = ""
                availableChapters = []
                onChaptersChanged?()
            }
            return
        }

        let rawTitleIndex = mediaPlayer.currentTitleIndex
        let resolvedTitleIndex: Int32 = rawTitleIndex >= 0 ? rawTitleIndex : 0
        let chapterCount = mediaPlayer.numberOfChapters(forTitle: resolvedTitleIndex)
        let signature = "\(resolvedTitleIndex):\(chapterCount)"
        guard signature != lastKnownChapterSignature else { return }
        lastKnownChapterSignature = signature

        guard chapterCount > 0 else {
            if !availableChapters.isEmpty {
                availableChapters = []
                onChaptersChanged?()
            }
            return
        }

        let descriptions = mediaPlayer.chapterDescriptions(ofTitle: resolvedTitleIndex)
        guard !descriptions.isEmpty else {
            if !availableChapters.isEmpty {
                availableChapters = []
                onChaptersChanged?()
            }
            return
        }

        let nextChapters = descriptions.enumerated().map { idx, desc in
            let startSec = max(0, Double(desc.timeOffset.intValue) / 1000.0)
            let durSec = max(0, Double(desc.durationTime.intValue) / 1000.0)
            let trimmed = (desc.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = trimmed.isEmpty ? String(localized: .playerFallbackChapter(idx + 1)) : trimmed
            return PlayerChapter(
                id: "vlc_ch_\(desc.titleIndex)_\(desc.chapterIndex)_\(idx)",
                title: title,
                startTime: startSec,
                duration: durSec
            )
        }

        availableChapters = nextChapters.sorted { $0.startTime < $1.startTime }
        onChaptersChanged?()
    }
}
#endif
