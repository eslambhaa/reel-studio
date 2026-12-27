// What the service uses from Cloudflare, on this computer: D1 over SQLite. Instagram is a list of canned answers.
import { DatabaseSync } from "node:sqlite";

class Statement {
  constructor(db, sql, values = []) { Object.assign(this, { db, sql, values }); }
  bind(...values) {
    if (values.length > 100) throw new Error("D1 takes 100 values at most");
    return new Statement(this.db, this.sql, values);
  }
  async all() { this.db.queries++; return { results: this.db.sqlite.prepare(this.sql).all(...this.values).map((r) => ({ ...r })) }; }
  async first(column) { const row = (await this.all()).results[0]; return row ? (column ? row[column] : row) : null; }
  async run() { this.db.queries++; return { meta: { changes: Number(this.db.sqlite.prepare(this.sql).run(...this.values).changes) } }; }
}

export class D1 {
  sqlite = new DatabaseSync(":memory:");
  queries = 0;
  prepare(sql) { return new Statement(this, sql); }
  async batch(list) {
    this.sqlite.exec("BEGIN");
    try {
      const done = [];
      for (const s of list) done.push(await s.run());
      this.sqlite.exec("COMMIT");
      return done;
    } catch (e) { this.sqlite.exec("ROLLBACK"); throw e; }
  }
  /// Everything stored, as one text.
  dump() {
    const tables = this.sqlite.prepare("SELECT name FROM sqlite_master WHERE type = 'table'").all();
    return JSON.stringify(tables.map((t) => this.sqlite.prepare(`SELECT * FROM "${t.name}"`).all()));
  }
}

export const refusal = (code, status = 400) => Response.json({ error: { code, message: "refused" } }, { status });
