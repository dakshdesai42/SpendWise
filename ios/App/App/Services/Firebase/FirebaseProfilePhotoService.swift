import Foundation
import FirebaseStorage
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseProfilePhotoService: ProfilePhotoService {
    private let db = Firestore.firestore()
    private let storage = Storage.storage()

    func uploadProfilePhoto(userId: String, imageData: Data) async throws -> String {
        let ref = storage.reference().child("profilePhotos/\(userId).jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        _ = try await ref.putDataAsync(imageData, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func updatePhotoURL(userId: String, url: String) async throws {
        try await db.collection("users").document(userId).updateData([
            "photoURL": url,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }
}
