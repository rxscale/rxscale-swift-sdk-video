import Foundation

// The JSON the waiting-room routes answer with and the bodies the client sends. Fields the SDK does
// not use are ignored; optional fields that are not set are left out of the bodies.

struct RegisterBody: Encodable {
    let shopUid: String
    let patientProfileUid: String
    let preferredDoctorUid: String?
    let visitReason: String?

    enum CodingKeys: String, CodingKey {
        case shopUid = "shop_uid"
        case patientProfileUid = "patient_profile_uid"
        case preferredDoctorUid = "preferred_doctor_uid"
        case visitReason = "visit_reason"
    }
}

struct PhoneBody: Encodable {
    let phoneNumber: String

    enum CodingKeys: String, CodingKey {
        case phoneNumber = "phone_number"
    }
}

struct RegisteredWire: Decodable {
    let queueUid: String

    enum CodingKeys: String, CodingKey {
        case queueUid = "queue_uid"
    }
}

struct StatusWire: Decodable {
    let status: String
    let position: Int
    let estimatedWaitMinutes: Int
    let onlineDoctorCount: Int

    enum CodingKeys: String, CodingKey {
        case status
        case position
        case estimatedWaitMinutes = "estimated_wait_minutes"
        case onlineDoctorCount = "online_doctor_count"
    }

    /// The status, or `nil` for a state the SDK does not know.
    func model() -> WaitingRoomStatus? {
        switch status {
        case "WAITING":
            return .waiting(position: position, estimatedWaitMinutes: estimatedWaitMinutes, doctorsOnline: onlineDoctorCount)
        case "ALLOCATED":
            return .allocated
        case "TIMED_OUT":
            return .timedOut
        case "CANCELLED":
            return .cancelled
        default:
            return nil
        }
    }
}

struct VideoTokenWire: Decodable {
    let token: String
    let videoRoomId: String

    enum CodingKeys: String, CodingKey {
        case token
        case videoRoomId = "video_room_id"
    }
}

struct PhoneWire: Decodable {
    let hasPhone: Bool
    let phoneMasked: String?

    enum CodingKeys: String, CodingKey {
        case hasPhone = "has_phone"
        case phoneMasked = "phone_masked"
    }

    /// The server sends `""` when no number is on file.
    func model() -> WaitingRoomPhone {
        let masked = phoneMasked.flatMap { $0.isEmpty ? nil : $0 }
        return WaitingRoomPhone(hasPhone: hasPhone, maskedNumber: masked)
    }
}

struct OnlineDoctorsWire: Decodable {
    let doctors: [OnlineDoctorWire]
}

struct OnlineDoctorWire: Decodable {
    let uid: String
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case uid
        case displayName = "display_name"
    }

    func model() -> OnlineDoctor {
        OnlineDoctor(uid: uid, displayName: displayName)
    }
}
