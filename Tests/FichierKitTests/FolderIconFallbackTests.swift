//
//  FolderIconFallbackTests.swift
//  FichierKitTests
//
//  Created for FichierKit Storage.
//

import Foundation
import Testing
@testable import FichierKit

#if canImport(UIKit)
import UIKit
#endif

@Suite("FolderIconFallback Tests")
struct FolderIconFallbackTests {
    @Test("Ancestor folder paths walk up hierarchy including share root")
    func ancestorFolderPathsHierarchy() {
        #expect(MediaCacheManager.ancestorFolderPaths(of: "/Trips/2026/Paris/") == ["Trips/2026", "Trips", ""])
        #expect(MediaCacheManager.ancestorFolderPaths(of: "Trips") == [""])
        #expect(MediaCacheManager.ancestorFolderPaths(of: "") == [])
    }

    #if canImport(UIKit)
    private func makeSolidImage(color: UIColor) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
    }

    @Test("Nested media populates ancestor fallback icons without overriding direct media")
    func nestedMediaPopulatesAncestorsAndRespectsDirectPriority() async {
        let cache = MediaCacheManager.shared
        let share = "TestShare_\(UUID().uuidString)"
        let conn = "conn_\(UUID().uuidString)"
        let nestedImage = makeSolidImage(color: .systemBlue)
        let directImage = makeSolidImage(color: .systemRed)

        cache.linkFolderIcon(
            nestedImage,
            childPath: "Trips/2026/Paris/photo.jpg",
            shareName: share,
            connectionID: conn,
            isVideo: false
        )

        // Allow utility Task in linkFolderIcon to persist to cache
        try? await Task.sleep(for: .milliseconds(150))

        let parisIcon = await cache.folderIcon(folderPath: "Trips/2026/Paris", shareName: share, connectionID: conn)
        let yearIcon = await cache.folderIcon(folderPath: "Trips/2026", shareName: share, connectionID: conn)
        let tripsIcon = await cache.folderIcon(folderPath: "Trips", shareName: share, connectionID: conn)
        let rootIcon = await cache.folderIcon(folderPath: "", shareName: share, connectionID: conn)

        #expect(parisIcon != nil)
        #expect(yearIcon != nil)
        #expect(tripsIcon != nil)
        #expect(rootIcon != nil)

        // Direct image in Trips should take priority over subfolder fallback
        let directKey = cache.folderIconKey(shareName: share, folderPath: "Trips", connectionID: conn, isVideo: false)
        await cache.saveThumbnailAsync(directImage, for: directKey)

        let updatedTripsIcon = await cache.folderIcon(folderPath: "Trips", shareName: share, connectionID: conn)
        #expect(updatedTripsIcon?.pngData() == directImage.pngData())
    }
    #endif
}
