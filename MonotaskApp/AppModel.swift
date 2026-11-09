import Observation
import MonotaskCore

@Observable
final class AppModel {
    let database: AppDatabase
    let transitions: TransitionService

    var deviceId: String { database.deviceId }

    init(database: AppDatabase) {
        self.database = database
        self.transitions = TransitionService(database: database)
    }

    static func live() throws -> AppModel {
        AppModel(database: try AppDatabase.live())
    }
}
