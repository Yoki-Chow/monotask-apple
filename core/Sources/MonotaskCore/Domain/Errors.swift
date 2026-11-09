public enum MonotaskError: Error, Equatable {
    case itemNotFound(id: String)
    case illegalTransition(method: String, kind: Kind, status: Status)
    case targetNotProject(id: String)
    case malformedHlc(String)
}
