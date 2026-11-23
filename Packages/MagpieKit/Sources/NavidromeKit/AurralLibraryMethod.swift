import Foundation

public enum AurralLibraryMethod: String, CaseIterable, Sendable {
    case ping
    public static let maxIdBytes = 1_024
    public static let writes: Set<AurralLibraryMethod> = []
    public static func allows(method: String, query: [URLQueryItem]) -> Bool { true }
}
