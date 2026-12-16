//! A synchronous SQLite connection for pi-durable's storage (chord's
//! `SqliteDatabase`, wrapped in TS by `src/host/sqlite.ts`).
//!
//! Statements run inside the JS call, as `node:sqlite` does: SQLite answers in
//! microseconds for the harness's queries, and the TS facade serializes them.

use std::path::PathBuf;

use nsh_core::JsonValue;
use nsh_core::prelude::*;
use rusqlite::types::{Value, ValueRef};
use rusqlite::{Connection, OpenFlags, params_from_iter};

/// One SQLite connection, in WAL mode with `synchronous = NORMAL`.
#[class]
pub struct Database {
    connection: Option<Connection>,
}

fn bind(params: &[JsonValue]) -> Result<Vec<Value>, String> {
    params
        .iter()
        .map(|value| match value {
            JsonValue::Null => Ok(Value::Null),
            JsonValue::Bool(b) => Ok(Value::Integer(i64::from(*b))),
            JsonValue::Number(n) => Ok(match n.as_i64() {
                Some(i) => Value::Integer(i),
                None => Value::Real(n.as_f64().unwrap_or(f64::NAN)),
            }),
            JsonValue::String(s) => Ok(Value::Text(s.clone())),
            other => Err(format!("SQLite cannot bind {other}")),
        })
        .collect()
}

fn column(value: ValueRef<'_>) -> JsonValue {
    match value {
        ValueRef::Null => JsonValue::Null,
        ValueRef::Integer(i) => JsonValue::from(i),
        ValueRef::Real(f) => serde_json::Number::from_f64(f).map_or(JsonValue::Null, JsonValue::Number),
        ValueRef::Text(t) => JsonValue::String(String::from_utf8_lossy(t).into_owned()),
        ValueRef::Blob(b) => JsonValue::Array(b.iter().map(|&x| JsonValue::from(x)).collect()),
    }
}

#[class]
impl Database {
    /// Opens (creating if needed) the database at `path`: absolute, or relative to the app's data directory
    /// (`process.dataDir`).
    pub fn new(path: String) -> Result<Self, String> {
        let mut full = PathBuf::from(&path);
        if full.is_relative() {
            let dir = nsh_core::data_dir().ok_or("the app has no data directory")?;
            full = dir.join(full);
        }
        if let Some(parent) = full.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let connection = Connection::open_with_flags(
            &full,
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_CREATE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )
        .map_err(|e| e.to_string())?;
        connection
            .execute_batch("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA busy_timeout = 5000;")
            .map_err(|e| e.to_string())?;
        Ok(Database { connection: Some(connection) })
    }

    fn open(&self) -> Result<&Connection, String> {
        self.connection.as_ref().ok_or_else(|| "SQLite database is closed".to_owned())
    }

    /// Runs SQL text without bindings; it may hold several statements.
    pub fn exec(&mut self, sql: String) -> Result<(), String> {
        self.open()?.execute_batch(&sql).map_err(|e| e.to_string())
    }

    /// Runs one statement; the rows it changed.
    pub fn run(&mut self, sql: String, params: Vec<JsonValue>) -> Result<f64, String> {
        let connection = self.open()?;
        let mut statement = connection.prepare_cached(&sql).map_err(|e| e.to_string())?;
        let changed = statement.execute(params_from_iter(bind(&params)?)).map_err(|e| e.to_string())?;
        Ok(changed as f64)
    }

    /// The rows of one statement, as objects keyed by column name.
    pub fn all(&mut self, sql: String, params: Vec<JsonValue>) -> Result<Vec<JsonValue>, String> {
        let connection = self.open()?;
        let mut statement = connection.prepare_cached(&sql).map_err(|e| e.to_string())?;
        let names: Vec<String> = statement.column_names().into_iter().map(str::to_owned).collect();
        let mut rows = statement.query(params_from_iter(bind(&params)?)).map_err(|e| e.to_string())?;
        let mut out = Vec::new();
        while let Some(row) = rows.next().map_err(|e| e.to_string())? {
            let mut object = serde_json::Map::with_capacity(names.len());
            for (index, name) in names.iter().enumerate() {
                object.insert(name.clone(), column(row.get_ref(index).map_err(|e| e.to_string())?));
            }
            out.push(JsonValue::Object(object));
        }
        Ok(out)
    }

    /// Closes the connection; later calls throw.
    pub fn close(&mut self) {
        self.connection = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_rows() {
        let dir = std::env::temp_dir().join(format!("pi-native-{}", std::process::id()));
        let mut db = Database::new(dir.join("t.db").to_string_lossy().into_owned()).unwrap();
        db.exec("CREATE TABLE IF NOT EXISTS t (a INTEGER, b TEXT, c REAL)".into()).unwrap();
        let n = db
            .run("INSERT INTO t VALUES (?, ?, ?)".into(), vec![JsonValue::from(7), JsonValue::from("x"), JsonValue::from(1.5)])
            .unwrap();
        assert_eq!(n, 1.0);
        let rows = db.all("SELECT * FROM t".into(), vec![]).unwrap();
        assert_eq!(rows, vec![serde_json::json!({ "a": 7, "b": "x", "c": 1.5 })]);
        db.close();
        assert!(db.exec("SELECT 1".into()).is_err());
        let _ = std::fs::remove_dir_all(dir);
    }
}
