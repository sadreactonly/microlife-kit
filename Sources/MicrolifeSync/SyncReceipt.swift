import Foundation

/// A durable commit identifier. Only exchange it over an authenticated, paired session.
public struct SyncReceipt: Equatable, Codable, Sendable {
  public let sourceID: UUID
  public let profileID: UUID
  public let revision: Int
  public let digest: Data

  public init(sourceID: UUID, profileID: UUID, revision: Int, digest: Data) {
    self.sourceID = sourceID
    self.profileID = profileID
    self.revision = revision
    self.digest = digest
  }
}
