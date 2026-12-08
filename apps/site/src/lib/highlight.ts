const zigKeywords = new Set([
  "and",
  "anytype",
  "break",
  "catch",
  "comptime",
  "const",
  "continue",
  "defer",
  "else",
  "enum",
  "error",
  "export",
  "extern",
  "false",
  "fn",
  "for",
  "if",
  "inline",
  "null",
  "or",
  "orelse",
  "packed",
  "pub",
  "return",
  "struct",
  "switch",
  "test",
  "true",
  "try",
  "undefined",
  "union",
  "unreachable",
  "var",
  "void",
  "while",
]);

const sqlKeywords = new Set([
  "ADD",
  "AND",
  "AS",
  "AUTOINCREMENT",
  "BETWEEN",
  "BIGINT",
  "BINARY_DOUBLE",
  "BLOB",
  "BOOL",
  "BYTES",
  "BOOLEAN",
  "BY",
  "CASCADE",
  "CONSTRAINT",
  "CREATE",
  "DECLARE",
  "DEFAULT",
  "DYNAMIC",
  "DELETE",
  "DISTINCT",
  "DOUBLE",
  "ENGINE",
  "ENFORCED",
  "EXISTS",
  "FLOAT64",
  "FETCH",
  "FIRST",
  "FROM",
  "GRANULARITY",
  "GENERATED",
  "GROUP",
  "HAVING",
  "IF",
  "IN",
  "IDENTITY",
  "INDEX",
  "INNER",
  "INSERT",
  "INT64",
  "INTEGER",
  "INTO",
  "IS",
  "ISNOTNULL",
  "ISNULL",
  "JOIN",
  "KEY",
  "LEFT",
  "LIKE",
  "MERGETREE",
  "MINMAX",
  "LIMIT",
  "LONG",
  "MATCHES",
  "NOT",
  "NULL",
  "NULLABLE",
  "OFFSET",
  "ON",
  "ONLY",
  "OR",
  "ORDER",
  "OUTER",
  "PRIMARY",
  "NUMBER",
  "REAL",
  "REGEX",
  "REFERENCES",
  "RIGHT",
  "ROWS",
  "SELECT",
  "SET",
  "STRING",
  "TABLE",
  "TAKE",
  "TEXT",
  "TUPLE",
  "TYPE",
  "UNIQUE",
  "UPDATE",
  "VALUES",
  "VARCHAR",
  "VARCHAR2",
  "WHERE",
]);

function esc(value: string): string {
  return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function span(kind: string, value: string): string {
  return `<span class="${kind}">${esc(value)}</span>`;
}

function isIdent(char: string): boolean {
  return /[A-Za-z0-9_]/.test(char);
}

function readWhile(source: string, start: number, pred: (char: string) => boolean): number {
  let i = start;
  while (i < source.length && pred(source[i])) i += 1;
  return i;
}

function highlightZig(source: string): string {
  let out = "";
  let i = 0;
  while (i < source.length) {
    const char = source[i];
    if (/\s/.test(char)) {
      const end = readWhile(source, i, (c) => /\s/.test(c));
      out += source.slice(i, end);
      i = end;
      continue;
    }
    if (char === "/" && source[i + 1] === "/") {
      const end = source.indexOf("\n", i);
      const stop = end === -1 ? source.length : end;
      out += span("cm", source.slice(i, stop));
      i = stop;
      continue;
    }
    if (char === '"') {
      let end = i + 1;
      while (end < source.length && source[end] !== '"') {
        end += source[end] === "\\" ? 2 : 1;
      }
      if (end < source.length) end += 1;
      out += span("st", source.slice(i, end));
      i = end;
      continue;
    }
    if (char === "@") {
      const end = readWhile(source, i + 1, isIdent);
      out += span("bi", source.slice(i, end));
      i = end;
      continue;
    }
    if (/[0-9]/.test(char)) {
      const end = readWhile(source, i, (c) => /[0-9]/.test(c));
      out += span("nu", source.slice(i, end));
      i = end;
      continue;
    }
    if (/[A-Za-z_]/.test(char)) {
      const end = readWhile(source, i, isIdent);
      const word = source.slice(i, end);
      if (zigKeywords.has(word)) out += span("kw", word);
      else if (source[end] === "(") out += span("fn", word);
      else if (/[A-Z]/.test(word[0])) out += span("ty", word);
      else out += esc(word);
      i = end;
      continue;
    }
    if (char === "." && /[A-Za-z_]/.test(source[i + 1] ?? "")) {
      const end = readWhile(source, i + 1, isIdent);
      const word = source.slice(i, end);
      if (source[end] === "(") out += span("fn", word);
      else if (/[A-Z]/.test(word[1] ?? "")) out += span("ty", word);
      else out += span("fd", word);
      i = end;
      continue;
    }
    if (char === ".") {
      out += span("op", ".");
      i += 1;
      continue;
    }
    const end = readWhile(source, i, (c) => !/[\s"'A-Za-z0-9_@.]/.test(c));
    out += span("op", source.slice(i, end === i ? i + 1 : end));
    i = end === i ? i + 1 : end;
  }
  return out;
}

type SqlTok = { kind: string; text: string };

function readQuoted(source: string, start: number, quote: string): number {
  let end = start + 1;
  while (end < source.length && source[end] !== quote) {
    end += source[end] === "\\" ? 2 : 1;
  }
  return end < source.length ? end + 1 : end;
}

function readClickHouseParam(source: string, start: number): number {
  if (source[start] !== "{" || source[start + 1] !== "p" || !/[0-9]/.test(source[start + 2] ?? "")) return start;
  let end = start + 2;
  while (/[0-9]/.test(source[end] ?? "")) end += 1;
  if (source[end] !== ":") return start;
  end += 1;
  if (source[end] === " ") end += 1;
  if (!/[A-Za-z_]/.test(source[end] ?? "")) return start;
  end = readWhile(source, end, isIdent);
  if (source[end] === "(") {
    end += 1;
    if (!/[A-Za-z_]/.test(source[end] ?? "")) return start;
    end = readWhile(source, end, isIdent);
    if (source[end] !== ")") return start;
    end += 1;
  }
  return source[end] === "}" ? end + 1 : start;
}

function lexSql(source: string): SqlTok[] {
  const tokens: SqlTok[] = [];
  let i = 0;
  while (i < source.length) {
    const char = source[i];
    if (/\s/.test(char)) {
      const end = readWhile(source, i, (c) => /\s/.test(c));
      tokens.push({ kind: "", text: source.slice(i, end) });
      i = end;
      continue;
    }
    if (char === "-" && source[i + 1] === "-") {
      const end = source.indexOf("\n", i);
      const stop = end === -1 ? source.length : end;
      tokens.push({ kind: "cm", text: source.slice(i, stop) });
      i = stop;
      continue;
    }
    if (char === '"' || char === "`" || char === "'") {
      const end = readQuoted(source, i, char);
      tokens.push({ kind: char === "'" ? "st" : "qi", text: source.slice(i, end) });
      i = end;
      continue;
    }
    if (/[0-9]/.test(char)) {
      const end = readWhile(source, i, (c) => /[0-9]/.test(c));
      tokens.push({ kind: "nu", text: source.slice(i, end) });
      i = end;
      continue;
    }
    if (/[A-Za-z_]/.test(char)) {
      const end = readWhile(source, i, isIdent);
      const word = source.slice(i, end);
      const kind = /^p\d+$/.test(word) ? "ph" : sqlKeywords.has(word.toUpperCase()) ? "kw" : "";
      tokens.push({ kind, text: word });
      i = end;
      continue;
    }
    if (char === "?" || char === "*") {
      tokens.push({ kind: "ph", text: char });
      i += 1;
      continue;
    }
    if ((char === ":" || char === "$") && /[0-9]/.test(source[i + 1] ?? "")) {
      const end = readWhile(source, i + 1, (c) => /[0-9]/.test(c));
      tokens.push({ kind: "ph", text: source.slice(i, end) });
      i = end;
      continue;
    }
    if (char === "@" && source[i + 1] === "p" && /[0-9]/.test(source[i + 2] ?? "")) {
      const end = readWhile(source, i + 2, (c) => /[0-9]/.test(c));
      tokens.push({ kind: "ph", text: source.slice(i, end) });
      i = end;
      continue;
    }
    const paramEnd = readClickHouseParam(source, i);
    if (paramEnd > i) {
      tokens.push({ kind: "ph", text: source.slice(i, paramEnd) });
      i = paramEnd;
      continue;
    }
    let end = i;
    while (end < source.length) {
      const next = source[end];
      if (/[\s"'`A-Za-z0-9_?*$]/.test(next)) break;
      if (next === "-" && source[end + 1] === "-") break;
      if (next === "{" && readClickHouseParam(source, end) > end) break;
      end += 1;
    }
    const stop = end === i ? i + 1 : end;
    tokens.push({ kind: "op", text: source.slice(i, stop) });
    i = stop;
  }
  return tokens;
}

function changedTokens(base: SqlTok[], next: SqlTok[]): Set<number> {
  const a = base.flatMap((token, index) => (token.kind === "" && /^\s+$/.test(token.text) ? [] : [index]));
  const b = next.flatMap((token, index) => (token.kind === "" && /^\s+$/.test(token.text) ? [] : [index]));
  const n = a.length;
  const m = b.length;
  const dp = Array.from({ length: n + 1 }, () => Array<number>(m + 1).fill(0));
  for (let i = n - 1; i >= 0; i -= 1) {
    for (let j = m - 1; j >= 0; j -= 1) {
      dp[i][j] = base[a[i]].text === next[b[j]].text ? dp[i + 1][j + 1] + 1 : Math.max(dp[i + 1][j], dp[i][j + 1]);
    }
  }
  const keep = new Set<number>();
  let i = 0;
  let j = 0;
  while (i < n && j < m) {
    if (base[a[i]].text === next[b[j]].text) {
      keep.add(b[j]);
      i += 1;
      j += 1;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) i += 1;
    else j += 1;
  }
  return new Set(b.filter((index) => !keep.has(index)));
}

function renderSql(tokens: SqlTok[], changed?: Set<number>): string {
  return tokens
    .map((token, index) => {
      const mark = changed?.has(index) ? "chg" : "";
      const kind = [token.kind, mark].filter(Boolean).join(" ");
      if (!kind) return esc(token.text);
      return `<span class="${kind}">${esc(token.text)}</span>`;
    })
    .join("");
}

function highlightSql(source: string): string {
  return renderSql(lexSql(source));
}

/** Hero SQL: same colors, with a mark on every token that differs from the SQLite statement. */
export function highlightSqlChange(source: string, base: string): string {
  const tokens = lexSql(source);
  if (source === base) return renderSql(tokens);
  return renderSql(tokens, changedTokens(lexSql(base), tokens));
}

/** Mark one field token, such as `.postgres`, inside highlighted Zig. */
export function markField(html: string, field: string): string {
  const from = `<span class="fd">${field}</span>`;
  return html.replaceAll(from, `<span class="fd chg">${field}</span>`);
}

function highlightShell(source: string): string {
  let out = "";
  let i = 0;
  let word = 0;
  while (i < source.length) {
    const char = source[i];
    if (/\s/.test(char)) {
      const end = readWhile(source, i, (c) => /\s/.test(c));
      out += source.slice(i, end);
      i = end;
      continue;
    }
    const end = readWhile(source, i, (c) => !/\s/.test(c));
    const token = source.slice(i, end);
    if (token.startsWith("--")) out += span("fl", token);
    else if (/^(git\+|https?:)/.test(token)) out += span("st", token);
    else if (word === 0) out += span("kw", token);
    else if (word === 1) out += span("fn", token);
    else out += span("tg", token);
    word += 1;
    i = end;
  }
  return out;
}

export function highlight(source: string, lang: "zig" | "sql" | "shell"): string {
  if (lang === "sql") return highlightSql(source);
  if (lang === "shell") return highlightShell(source);
  return highlightZig(source);
}

export function markLines(html: string, hot: readonly number[]): string {
  const marked = new Set(hot);
  return html
    .split("\n")
    .map((line, index) => {
      const body = line.length > 0 ? line : " ";
      const kind = marked.has(index) ? "line hot" : "line";
      return `<span class="${kind}">${body}</span>`;
    })
    .join("");
}
