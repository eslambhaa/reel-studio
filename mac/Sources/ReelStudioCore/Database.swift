import Foundation
import SQLite3

public enum DatabaseError: Error, Equatable {
  case damaged
  case newerVersion(Int)
  case failed(String)
}

enum SQLValue {
  case text(String)
  case integer(Int64)
  case null

  init(_ text: String?) { self = text.map(SQLValue.text) ?? .null }
  init(_ number: Int?) { self = number.map { .integer(Int64($0)) } ?? .null }
}

/// One SQLite connection. Not thread-safe: `ReelStore` keeps it inside an actor.
final class Database {
  private let handle: OpaquePointer

  init(file: URL) throws {
    var handle: OpaquePointer?
    let code = sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
    guard code == SQLITE_OK, let handle else {
      let error = Self.error(code, handle)
      sqlite3_close_v2(handle)
      throw error
    }
    self.handle = handle
    sqlite3_busy_timeout(handle, 5000)
    // The first read is what tells a damaged file from a good one.
    _ = try query("PRAGMA schema_version") { $0.integer(0) }
    try execute("PRAGMA foreign_keys = ON")
  }

  deinit { sqlite3_close_v2(handle) }

  /// Runs one or more statements without parameters.
  func execute(_ sql: String) throws {
    let code = sqlite3_exec(handle, sql, nil, nil, nil)
    guard code == SQLITE_OK else { throw Self.error(code, handle) }
  }

  func run(_ sql: String, _ values: [SQLValue]) throws {
    _ = try query(sql, values) { _ in }
  }

  func query<T>(_ sql: String, _ values: [SQLValue] = [], read: (Row) throws -> T) throws -> [T] {
    var statement: OpaquePointer?
    let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
    guard code == SQLITE_OK, let statement else { throw Self.error(code, handle) }
    defer { sqlite3_finalize(statement) }
    for (index, value) in values.enumerated() { try bind(value, at: Int32(index + 1), in: statement) }
    var rows: [T] = []
    while true {
      switch sqlite3_step(statement) {
      case SQLITE_ROW: rows.append(try read(Row(statement: statement)))
      case SQLITE_DONE: return rows
      case let code: throw Self.error(code, handle)
      }
    }
  }

  func transaction<T>(_ body: () throws -> T) throws -> T {
    try execute("BEGIN IMMEDIATE")
    do {
      let result = try body()
      try execute("COMMIT")
      return result
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }

  private func bind(_ value: SQLValue, at index: Int32, in statement: OpaquePointer) throws {
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // SQLITE_TRANSIENT
    let code =
      switch value {
      // With its length: a text may hold a NUL character, and SQLite would cut it there.
      case .text(let text):
        sqlite3_bind_text64(statement, index, text, UInt64(text.utf8.count), copy, UInt8(SQLITE_UTF8))
      case .integer(let number): sqlite3_bind_int64(statement, index, number)
      case .null: sqlite3_bind_null(statement, index)
      }
    guard code == SQLITE_OK else { throw Self.error(code, handle) }
  }

  private static func error(_ code: Int32, _ handle: OpaquePointer?) -> DatabaseError {
    switch code & 0xFF {
    case SQLITE_NOTADB, SQLITE_CORRUPT: .damaged
    default: .failed(handle.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error \(code)")
    }
  }

  struct Row {
    let statement: OpaquePointer

    func optionalInteger(_ column: Int32) -> Int? {
      sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, column))
    }
    func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
    func text(_ column: Int32) -> String? {
      guard let bytes = sqlite3_column_text(statement, column) else { return nil }
      let count = Int(sqlite3_column_bytes(statement, column))
      return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }
    func requiredText(_ column: Int32) throws -> String {
      guard let value = text(column) else { throw DatabaseError.failed("Missing value in column \(column)") }
      return value
    }
  }
}
