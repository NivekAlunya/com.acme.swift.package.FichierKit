//
//  DefaultMediaSortPreferenceStore.swift
//  FichierKit
//

import Foundation
import Wappn

/// Thread-safe `UserDefaults` store remembering the last chosen sort configuration per media source.
public final class DefaultMediaSortPreferenceStore: MediaSortPreferenceStoreProtocol, @unchecked Sendable {
    public static let shared = DefaultMediaSortPreferenceStore()

    private let userDefaults: UserDefaults
    private let keyPrefix = "FichierTV_SortPreference_v1_"

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func savePreference(_ preference: MediaSortPreference, for sourceID: String) {
        do {
            let encoded = try JSONEncoder().encode(preference)
            userDefaults.set(encoded, forKey: keyPrefix + sourceID)
        } catch {
            loge("Failed to encode sort preference for \(FichierKitLog.redacted(sourceID)): \(error.localizedDescription)")
        }
    }

    public func preference(for sourceID: String) -> MediaSortPreference? {
        guard let data = userDefaults.data(forKey: keyPrefix + sourceID) else {
            return nil
        }
        do {
            return try JSONDecoder().decode(MediaSortPreference.self, from: data)
        } catch {
            loge("Failed to decode sort preference for \(FichierKitLog.redacted(sourceID)): \(error.localizedDescription)")
            return nil
        }
    }
}
