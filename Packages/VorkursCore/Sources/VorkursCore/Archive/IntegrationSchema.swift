extension ArchiveStore {
    static let integrationSchema = """
        ALTER TABLE operations ADD COLUMN known_item_id TEXT;
        CREATE TABLE client_activity(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            principal TEXT NOT NULL,
            integration TEXT NOT NULL,
            action TEXT NOT NULL,
            outcome TEXT NOT NULL,
            occurred_at REAL NOT NULL,
            elapsed_ms INTEGER NOT NULL
        );
        CREATE INDEX client_activity_age ON client_activity(occurred_at);
        CREATE TABLE client_last_request(
            principal TEXT PRIMARY KEY NOT NULL,
            occurred_at REAL NOT NULL
        );
        PRAGMA user_version=6;
        """
}
