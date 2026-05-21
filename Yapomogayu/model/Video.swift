import Foundation
import SwiftUI
import AVKit
import AVFoundation

extension Notification.Name {
    static let videoDidFinish = Notification.Name("videoDidFinish")
}

class Video: ObservableObject, Identifiable, Codable, Equatable {
    let id: Int
    let width: Int
    let height: Int
    let duration: Int
    let image: String
    let user: VideoOwner
    let videoFiles: [VideoFile]
    let videoPictures: [VideoPicture]
    
    // Store observers to ensure they're retained
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    
    init(id: Int, width: Int, height: Int, duration: Int, image: String, user: VideoOwner, videoFiles: [VideoFile], videoPictures: [VideoPicture]) {
        self.id = id
        self.width = width
        self.height = height
        self.duration = duration
        self.image = image
        self.user = user
        self.videoFiles = videoFiles
        self.videoPictures = videoPictures
        
    }
    
    static func == (lhs: Video, rhs: Video) -> Bool {
        return lhs.id == rhs.id
    }
    
    enum CodingKeys: String, CodingKey {
        case id, width, height, duration, image, user
        case videoFiles = "video_files"
        case videoPictures = "video_pictures"
    }
    
    var bestVideoURL: String {
        // If this is a bundled video (link starts with bundle://), return empty
        // The cachedVideoURL will handle finding the bundled file
        if let firstVideo = videoFiles.first, firstVideo.link.hasPrefix("bundle://") {
            return "" // Bundle videos don't need remote URL
        }
        
        if let hdVideo = videoFiles.first(where: { $0.quality == "hd" }) {
            return hdVideo.link
        } else if let sdVideo = videoFiles.first(where: { $0.quality == "sd" }) {
            return sdVideo.link
        } else if let firstVideo = videoFiles.first {
            return firstVideo.link
        }
        return ""
    }
    
    // Get cached URL if available, otherwise return remote URL
    var cachedVideoURL: URL {
        let remoteURL = bestVideoURL
        let cacheManager = VideoCacheManager.shared
        
        // Check if bundled or cached (always check vid1 for first video)
        // For first video, we'll check vid1.mp4
        if let cachedURL = cacheManager.getCachedURL(for: id, remoteURL: remoteURL, isFirstVideo: false) {
            return cachedURL
        }
        
        // Return remote URL (will be used while downloading)
        return URL(string: remoteURL) ?? URL(string: "https://example.com")!
    }
    
    // Store player to allow recreation when cache becomes available
    private var _player: AVPlayer?
    
    var player: AVPlayer? {
        get {
            // Create player if needed (one-time, lazy)
            if _player == nil {
                let playerCreationStartTime = Date()
                let url = self.cachedVideoURL
                print("🎬 [PLAYER] Creating player for video ID: \(id)")
                print("🎬 [PLAYER] Video URL: \(url.isFileURL ? "LOCAL CACHE ✅" : "REMOTE ⏳")")

                // If not cached, kick off background download. We do NOT swap the live
                // player when the download finishes — that interrupts playback and is
                // why videos appeared to "start then stop". The cache is used the next
                // time the user scrolls back to this video.
                if !url.isFileURL {
                    Task {
                        await VideoCacheManager.shared.downloadVideo(videoId: self.id, remoteURL: self.bestVideoURL)
                    }
                }

                let playerItem = AVPlayerItem(url: url)
                playerItem.preferredForwardBufferDuration = 4.0
                playerItem.canUseNetworkResourcesForLiveStreamingWhilePaused = true

                self.statusObserver = playerItem.observe(\.status, options: [.new]) { item, _ in
                    switch item.status {
                    case .readyToPlay:
                        let duration = Date().timeIntervalSince(playerCreationStartTime)
                        print("✅ [PLAYER] Video ID \(self.id) ready to play (took \(String(format: "%.3f", duration))s)")
                    case .failed:
                        print("❌ [PLAYER] Video ID \(self.id) failed: \(item.error?.localizedDescription ?? "unknown")")
                    default:
                        break
                    }
                }

                // Post a notification when the video ends so ContentView can
                // advance the scroll position to the next video.
                self.endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: playerItem,
                    queue: .main
                ) { [weak self] _ in
                    guard let self = self else { return }
                    NotificationCenter.default.post(
                        name: .videoDidFinish,
                        object: nil,
                        userInfo: ["videoId": self.id]
                    )
                }

                let p = AVPlayer(playerItem: playerItem)
                // Let AVPlayer wait for adequate buffer before starting/resuming.
                // Setting this to false caused immediate playback then stalls on slow networks.
                p.automaticallyWaitsToMinimizeStalling = true
                p.allowsExternalPlayback = true

                _player = p
            }

            return _player
        }
    }

    deinit {
        statusObserver?.invalidate()
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        _player?.pause()
        _player?.replaceCurrentItem(with: nil)
    }
    
    // Preload video by starting buffering without playing
    func preload() {
        let preloadStartTime = Date()
        print("📥 [PRELOAD] Starting preload for video ID: \(id) at \(preloadStartTime)")
        
        guard let player = player else {
            print("❌ [PRELOAD] Player is nil for video ID: \(id)")
            return
        }
        
        // Start buffering by seeking to start (this triggers download)
        // The seek operation itself starts buffering, so we don't need preroll
        player.seek(to: .zero) { finished in
            let preloadDuration = Date().timeIntervalSince(preloadStartTime)
            if finished {
                print("✅ [PRELOAD] Preload seek completed for video ID \(self.id) in \(String(format: "%.3f", preloadDuration))s")
            } else {
                print("⚠️ [PRELOAD] Preload seek failed for video ID \(self.id) after \(String(format: "%.3f", preloadDuration))s")
            }
        }
    }
}

struct VideoFile: Codable, Equatable {
    let id: Int
    let quality: String?
    let fileType: String
    let width: Int
    let height: Int
    let link: String
    
    enum CodingKeys: String, CodingKey {
        case id, quality, width, height, link
        case fileType = "file_type"
    }
}

struct VideoPicture: Codable, Equatable {
    let id: Int
    let picture: String
    let nr: Int
}

struct VideoOwner: Codable, Equatable {
    let id: Int
    let name: String
    let url: String
}


