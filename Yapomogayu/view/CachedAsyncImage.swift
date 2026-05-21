import SwiftUI
import UIKit

struct CachedAsyncImage: View {
    let urlString: String
    @State private var image: UIImage?
    @State private var failed = false
    @State private var loadToken = 0

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if failed {
                Color.black
            } else {
                ZStack {
                    Color.black
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.8)
                }
            }
        }
        .onAppear { load() }
        .onChange(of: urlString) { _, _ in
            image = nil
            failed = false
            load()
        }
    }

    private func load() {
        // Synchronous hit on memory/disk cache for instant rendering
        if let cached = ImageCacheManager.shared.cachedImage(for: urlString) {
            image = cached
            return
        }
        let token = loadToken + 1
        loadToken = token
        Task {
            let result = await ImageCacheManager.shared.loadImage(from: urlString)
            guard token == loadToken else { return }
            if let img = result {
                image = img
            } else {
                failed = true
            }
        }
    }
}
