import Foundation
import SwiftUI
import AVKit
import AVFoundation

@MainActor
class VideoService: ObservableObject {
    @Published var videos: [Video] = []
    @Published var isLoading = false
    @Published var isLoadingMore = false
    @Published var error: String?
    @Published var areVideosReady = false

    private var sourceVideos: [Video] = []
    private var displayedCycles = 0

    func fetchCharityVideos() {
        error = nil

        Task {
            // 1) Show cached feed immediately (if any) so user sees content instantly
            if let cached = await PamagayuAPI.shared.cachedFeed(kind: .video, perPage: 50) {
                let mapped = cached.data.compactMap { Self.mapToVideo($0, cycle: 0) }
                if !mapped.isEmpty {
                    print("⚡ [CACHE] Showing \(mapped.count) cached videos instantly")
                    self.sourceVideos = cached.data.compactMap { Self.makeSourceTemplate($0) }
                    self.videos = mapped
                    self.displayedCycles = 1
                    self.areVideosReady = true
                    self.isLoading = false
                }
            }

            // 2) If nothing cached, show loading state
            if self.videos.isEmpty {
                self.isLoading = true
                self.areVideosReady = false
                self.sourceVideos = []
                self.displayedCycles = 0
            }

            // 3) Refresh from network in background
            do {
                let response = try await PamagayuAPI.shared.feed(kind: .video, perPage: 50)
                let mapped = response.data.compactMap { Self.mapToVideo($0, cycle: 0) }

                print("🌐 [API] Loaded \(mapped.count) videos from backend")

                // Only swap the list if the data actually changed (by ID order)
                let oldIDs = self.videos.prefix(mapped.count).map { $0.id % Self.cycleStride }
                let newIDs = response.data.map { $0.id }
                let changed = Array(oldIDs) != newIDs

                if changed || self.videos.isEmpty {
                    self.sourceVideos = response.data.compactMap { Self.makeSourceTemplate($0) }
                    self.videos = mapped
                    self.displayedCycles = 1
                    self.areVideosReady = !mapped.isEmpty
                    print("🔄 [API] Video feed refreshed from network")
                } else {
                    print("✅ [API] Cache matches network — no UI swap needed")
                }
                self.isLoading = false

                if mapped.isEmpty && self.videos.isEmpty {
                    self.error = "Видео не найдены"
                }
            } catch {
                print("❌ [API] Failed to load videos: \(error.localizedDescription)")
                self.isLoading = false
                // Only show error if we have nothing cached to display
                if self.videos.isEmpty {
                    self.error = "Не удалось загрузить видео: \(error.localizedDescription)"
                }
            }
        }
    }

    func loadMoreVideos() {
        guard !isLoadingMore, !sourceVideos.isEmpty else { return }
        isLoadingMore = true

        let cycle = displayedCycles
        let nextCycle = sourceVideos.compactMap { Self.cloneVideo($0, cycle: cycle) }

        videos.append(contentsOf: nextCycle)
        displayedCycles += 1
        isLoadingMore = false

        print("🔁 [API] Appended cycle \(displayedCycles) — total videos in feed: \(videos.count)")
    }

    private static func makeSourceTemplate(_ post: FeedPost) -> Video? {
        return mapToVideo(post, cycle: 0)
    }

    private static func mapToVideo(_ post: FeedPost, cycle: Int) -> Video? {
        let urlString = post.mediaUrl.absoluteString
        let id = uniqueID(forBaseID: post.id, cycle: cycle)

        let videoFile = VideoFile(
            id: id,
            quality: "hd",
            fileType: "video/mp4",
            width: 1080,
            height: 1920,
            link: urlString
        )

        let owner = VideoOwner(
            id: 1,
            name: post.title,
            url: ""
        )

        var pictures: [VideoPicture] = []
        if let thumb = post.thumbnailUrl {
            pictures.append(VideoPicture(id: id, picture: thumb.absoluteString, nr: 0))
        }

        return Video(
            id: id,
            width: 1080,
            height: 1920,
            duration: 0,
            image: post.thumbnailUrl?.absoluteString ?? "",
            user: owner,
            videoFiles: [videoFile],
            videoPictures: pictures
        )
    }

    private static func cloneVideo(_ src: Video, cycle: Int) -> Video {
        let baseID = src.id % cycleStride
        let newID = uniqueID(forBaseID: baseID, cycle: cycle)

        let newFiles = src.videoFiles.map { vf in
            VideoFile(id: newID, quality: vf.quality, fileType: vf.fileType,
                      width: vf.width, height: vf.height, link: vf.link)
        }
        let newPictures = src.videoPictures.map { p in
            VideoPicture(id: newID, picture: p.picture, nr: p.nr)
        }
        return Video(
            id: newID,
            width: src.width,
            height: src.height,
            duration: src.duration,
            image: src.image,
            user: src.user,
            videoFiles: newFiles,
            videoPictures: newPictures
        )
    }

    private static let cycleStride = 100_000

    private static func uniqueID(forBaseID baseID: Int, cycle: Int) -> Int {
        baseID + cycle * cycleStride
    }

    func downloadVideoImmediately(videoId: Int, remoteURL: String) async {
        let cacheManager = VideoCacheManager.shared
        print("🚀 [CACHE] Downloading video \(videoId) immediately (priority)")
        await cacheManager.downloadVideo(videoId: videoId, remoteURL: remoteURL)
    }
}
