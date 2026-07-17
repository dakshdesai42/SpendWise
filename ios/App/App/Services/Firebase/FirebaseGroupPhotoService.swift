import Foundation
import FirebaseCore
import FirebaseStorage
import SpendWiseNativeCore

/// Uploads Split group cover photos to Firebase Storage. Mirrors
/// `FirebaseProfilePhotoService`, but writes to `groupPhotos/<groupId>/cover.jpg`.
final class FirebaseGroupPhotoService: GroupPhotoService {
    private lazy var storage: Storage = {
        guard let bucket = FirebaseApp.app()?.options.storageBucket?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bucket.isEmpty else {
            return Storage.storage()
        }
        let bucketURL = bucket.hasPrefix("gs://") ? bucket : "gs://\(bucket)"
        return Storage.storage(url: bucketURL)
    }()

    func uploadGroupPhoto(groupId: String, imageData: Data) async throws -> String {
        // Per-group folder so Storage rules can match the groupId cleanly
        // (`groupPhotos/{groupId}/cover.jpg`) and check membership in Firestore.
        let ref = storage.reference().child("groupPhotos/\(groupId)/cover.jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        _ = try await ref.putDataAsync(imageData, metadata: metadata)
        let url = try await downloadURLWithRetry(for: ref)
        return cacheBustedURL(from: url).absoluteString
    }

    private func cacheBustedURL(from url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var queryItems = components.queryItems ?? []
        queryItems.removeAll { $0.name == "swv" }
        queryItems.append(URLQueryItem(name: "swv", value: UUID().uuidString))
        components.queryItems = queryItems
        return components.url ?? url
    }

    private func downloadURLWithRetry(
        for reference: StorageReference,
        maxAttempts: Int = 5
    ) async throws -> URL {
        var lastError: Error?
        for attempt in 1...maxAttempts {
            do {
                return try await reference.downloadURL()
            } catch {
                lastError = error
                let nsError = error as NSError
                let shouldRetry = StorageErrorCode(rawValue: nsError.code) == .objectNotFound
                guard shouldRetry, attempt < maxAttempts else { throw error }
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 300_000_000)
            }
        }
        throw lastError ?? URLError(.cannotCreateFile)
    }
}
