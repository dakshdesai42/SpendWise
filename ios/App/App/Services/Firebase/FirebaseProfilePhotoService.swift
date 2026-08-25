import Foundation
import FirebaseCore
import FirebaseStorage
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseProfilePhotoService: ProfilePhotoService {
    private let db = Firestore.firestore()
    private lazy var storage: Storage = {
        guard let bucket = FirebaseApp.app()?.options.storageBucket?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bucket.isEmpty else {
            return Storage.storage()
        }

        let bucketURL = bucket.hasPrefix("gs://") ? bucket : "gs://\(bucket)"
        return Storage.storage(url: bucketURL)
    }()

    func uploadProfilePhoto(userId: String, imageData: Data) async throws -> String {
        let ref = storage.reference().child("profilePhotos/\(userId).jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        _ = try await ref.putDataAsync(imageData, metadata: metadata)
        let url = try await downloadURLWithRetry(for: ref)
        return cacheBustedURL(from: url).absoluteString
    }

    func updatePhotoURL(userId: String, url: String) async throws {
        try await db.collection("users").document(userId).updateData([
            "photoURL": url,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        // Mirror into the public identity doc so friends/group members see the
        // new avatar. Empty url clears it. Best-effort: a failed mirror must
        // not fail the primary write.
        let publicRef = db.collection("publicProfiles").document(userId)
        if url.isEmpty {
            try? await publicRef.setData([
                "photoURL": FieldValue.delete(),
                "updatedAt": FieldValue.serverTimestamp(),
            ], merge: true)
        } else {
            try? await publicRef.setData([
                "photoURL": url,
                "updatedAt": FieldValue.serverTimestamp(),
            ], merge: true)
        }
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
                let errorCode = StorageErrorCode(rawValue: nsError.code)
                let shouldRetry = errorCode == .objectNotFound
                    || nsError.localizedDescription.localizedCaseInsensitiveContains("does not exist")

                guard shouldRetry, attempt < maxAttempts else {
                    throw error
                }

                try await Task.sleep(nanoseconds: UInt64(attempt) * 300_000_000)
            }
        }

        throw lastError ?? NSError(
            domain: "FirebaseProfilePhotoService",
            code: 500,
            userInfo: [NSLocalizedDescriptionKey: "Couldn’t generate a download URL for the uploaded profile photo."]
        )
    }
}
