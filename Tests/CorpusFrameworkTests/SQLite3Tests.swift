import SQLite3
import XCTest

final class SQLite3Tests: XCTestCase {
    /// The system's library has what Apple's does and apps count on: full-text search and JSON.
    func testFullTextSearchAndJSON() {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE VIRTUAL TABLE notes USING fts5(text, tokenize='unicode61 remove_diacritics 2');
            INSERT INTO notes VALUES ('Meet at the café'), ('No signal after the bridge');
            """, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        XCTAssertEqual(first(db, "SELECT text FROM notes WHERE notes MATCH '\"caf\"*'"), "Meet at the café")
        XCTAssertEqual(first(db, #"SELECT json_extract('{"a":{"b":"c"}}', '$.a.b')"#), "c")
    }

    private func first(_ db: OpaquePointer?, _ sql: String) -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_text(statement, 0).map { String(cString: $0) }
    }
}
