"""The Forever TrinityCore world's SQL files replayed in SQLite, each row of ours with its writer.

MySQL's statements are translated to SQLite's dialect token by token (strings, backticks,
INSERT IGNORE, ON DUPLICATE KEY UPDATE, multi-table DELETE, @variables, MySQL's own functions as
Python functions), and run by SQLite itself, so every WHERE, subquery and INSERT ... SELECT is
evaluated as a database would, never by a reimplementation. Statements on tables we never read run
too (their tables exist when the dump holds them), because ours are often filled from them.

Each table we read (TRACKED) gets triggers keeping, in _prov, the file and line of the statement
that last wrote each row (inserted it, or changed a column we pass on) and whether any file a caller
marked (`taint`) ever did. A statement
SQLite refuses is recorded with its error when it writes a table we read, else ignored (a table we
did not load, MySQL's information_schema...).
"""
import math
import re
import sqlite3

# the tables we read, each with the columns whose values we pass on: a row's writer is the last
# statement that inserted it or changed one of these (an UPDATE of every spawn's health is no
# writer of where it spawns)
TRACKED = {
    "creature": ("id", "map", "position_x", "position_y"),
    "gameobject": ("id", "map", "position_x", "position_y"),
    "npc_vendor": ("entry", "item", "maxcount", "incrtime", "ExtendedCost", "type"),
    "trainer": ("Id", "Type"),
    "trainer_spell": ("TrainerId", "SpellId", "MoneyCost", "ReqSkillLine", "ReqSkillRank", "ReqLevel"),
    "creature_trainer": ("CreatureID", "TrainerID"),
    "creature_queststarter": ("id", "quest"),
    "creature_questender": ("id", "quest"),
    "gameobject_queststarter": ("id", "quest"),
    "gameobject_questender": ("id", "quest"),
    "gameobject_template": ("entry", "type"),
}


class Unsupported(Exception):
    pass


# ---- splitting a file into statements, with each statement's first line --------------------------

_SCAN = re.compile(r"'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"|`[^`]*`|--[^\n]*|#[^\n]*|/\*.*?\*/|;|\n",
                   re.S)


def statements(text):
    """(line, statement text without comments) for each statement of text; MySQL's executable
    comments (/*!...*/) are dropped with the rest."""
    out, line, first, parts, pos = [], 1, None, [], 0
    for m in _SCAN.finditer(text):
        tok = m.group()
        if tok == "\n":
            line += 1
            continue
        if tok.startswith(("--", "#", "/*")):
            line += tok.count("\n")
            parts.append(text[pos:m.start()])
            parts.append(" ")
            pos = m.end()
            continue
        if first is None and text[pos:m.start()].strip():
            first = line
        if tok == ";":
            parts.append(text[pos:m.start()])
            body = "".join(parts).strip()
            if body:
                out.append((first or line, body))
            parts, pos, first = [], m.end(), None
            continue
        if first is None:
            first = line
        line += tok.count("\n")
    rest = ("".join(parts) + text[pos:]).strip()
    if rest:
        out.append((first or line, rest))
    return out


# ---- tokens --------------------------------------------------------------------------------------

_TOK = re.compile(r"\s+|(?P<s>'(?:[^'\\]|\\.|'')*')|(?P<d>\"(?:[^\"\\]|\\.)*\")|(?P<b>`[^`]*`)"
                  r"|(?P<h>[xX]'[0-9A-Fa-f]*'|0x[0-9A-Fa-f]+)"
                  r"|(?P<n>\d+\.\d*(?:[eE][-+]?\d+)?|\.\d+(?:[eE][-+]?\d+)?|\d+(?:[eE][-+]?\d+)?)"
                  r"|(?P<v>@@?[A-Za-z_][A-Za-z0-9_.]*)|(?P<w>[A-Za-z_][A-Za-z0-9_$]*)"
                  r"|(?P<o>:=|<=>|<<|>>|<>|!=|<=|>=|\|\||&&|[-+*/%=<>(),.;!~|&^])")
_ESC = {"0": "\0", "b": "\b", "n": "\n", "r": "\r", "t": "\t", "Z": "\x1a"}


def _unquote(s):
    body = s[1:-1]
    out, i = [], 0
    while i < len(body):
        c = body[i]
        if c == "\\" and i + 1 < len(body):
            out.append(_ESC.get(body[i + 1], body[i + 1]))
            i += 2
        elif c == s[0] and i + 1 < len(body) and body[i + 1] == s[0]:
            out.append(c)
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def tokens(text):
    out, pos = [], 0
    while pos < len(text):
        m = _TOK.match(text, pos)
        if not m:
            raise Unsupported(f"cannot read {text[pos:pos + 40]!r}")
        pos = m.end()
        k = m.lastgroup
        if k is None:
            continue
        v = m.group(k)
        if k in ("s", "d"):
            out.append(("str", _unquote(v)))
        elif k == "b":
            out.append(("id", v[1:-1]))
        elif k == "h":
            out.append(("num", int(v[2:], 16)) if v.startswith("0x") else ("blob", v))
        elif k == "n":
            out.append(("num", v))
        elif k == "v":
            out.append(("var", v.lower()))
        elif k == "w":
            out.append(("w", v))
        else:
            out.append(("op", v))
    return out


def _sq(s):
    return "'" + s.replace("'", "''") + "'"


def _is(tok, word):
    return tok[0] == "w" and tok[1].upper() == word


def _name(tok):
    return tok[1] if tok[0] in ("w", "id") else None


# ---- MySQL to SQLite -----------------------------------------------------------------------------

# MySQL's operators SQLite spells otherwise (|| and && are OR and AND in MySQL's default mode;
# MySQL's / divides as numbers, SQLite's as integers when both are)
_OPS = {"<=>": " IS ", "||": " OR ", "&&": " AND ", "!": " NOT ", "!=": "<>", "/": "*1.0/"}
_WORDS = {"DIV": "/", "MOD": "%", "XOR": "<>"}


def _row_lists(toks):
    """MySQL's `(a, b) IN ((1, 2), (3, 4))`: SQLite takes a list of rows only as IN (VALUES ...)."""
    out, i = [], 0
    while i < len(toks):
        out.append(toks[i])
        if _is(toks[i], "IN") and i + 2 < len(toks) and toks[i + 1] == ("op", "(") and toks[i + 2] == ("op", "("):
            d, j, comma = 0, i + 2, False
            while j < len(toks):
                if toks[j] == ("op", "("):
                    d += 1
                elif toks[j] == ("op", ")"):
                    d -= 1
                    if d == 0:
                        break
                elif toks[j] == ("op", ",") and d == 1:
                    comma = True
                j += 1
            if comma:
                out.append(toks[i + 1])
                out.append(("w", "VALUES"))
                i += 2
                continue
        i += 1
    return out


def _no_dual(toks):
    """MySQL's `SELECT ... FROM DUAL`: SQLite selects without a FROM."""
    out = []
    for i, t in enumerate(toks):
        if _is(t, "DUAL") and out and _is(out[-1], "FROM"):
            out.pop()
            continue
        out.append(t)
    return out


def render(toks, vars):
    toks = _row_lists(_no_dual(toks))
    out = []
    for kind, v in toks:
        if kind == "str":
            out.append(_sq(v))
        elif kind == "id":
            out.append('"' + v + '"')
        elif kind in ("num", "blob"):
            out.append(str(v))
        elif kind == "var":
            if v not in vars:
                raise Unsupported(f"the variable {v} is not set")
            val = vars[v]
            out.append("NULL" if val is None else _sq(val) if isinstance(val, str) else repr(val))
        elif kind == "w":
            out.append(_WORDS.get(v.upper(), v))
        else:
            out.append(_OPS.get(v, v))
    return " ".join(out)


def _find(toks, word, start=0):
    """The index of the first word at or after start outside parentheses, or -1."""
    d = 0
    for i in range(start, len(toks)):
        t = toks[i]
        if t == ("op", "("):
            d += 1
        elif t == ("op", ")"):
            d -= 1
        elif d == 0 and _is(t, word):
            return i
    return -1


def _insert(toks, head, vars):
    i, ignore = 1, False
    while i < len(toks) and toks[i][0] == "w" and toks[i][1].upper() in ("IGNORE", "INTO", "LOW_PRIORITY",
                                                                      "HIGH_PRIORITY", "DELAYED"):
        ignore = ignore or toks[i][1].upper() == "IGNORE"
        i += 1
    table = _name(toks[i])
    rest = toks[i:]
    tail = ""
    dup = _find(rest, "ON")
    if dup >= 0 and dup + 3 < len(rest) and _is(rest[dup + 1], "DUPLICATE"):
        assigns, fixed, j = rest[dup + 4:], [], 0
        while j < len(assigns):
            if _is(assigns[j], "VALUES") and j + 3 < len(assigns) and assigns[j + 1] == ("op", "("):
                fixed.append(("w", 'excluded."' + assigns[j + 2][1] + '"'))
                j += 4
                continue
            fixed.append(assigns[j])
            j += 1
        tail = " ON CONFLICT DO UPDATE SET " + render(fixed, vars)
        rest = rest[:dup]
    verb = "INSERT OR IGNORE" if head == "INSERT" and ignore else head
    if any(_is(t, "SELECT") for t in rest) and tail:
        # SQLite needs a WHERE before an upsert's ON CONFLICT when the rows come from a SELECT
        if _find(rest, "WHERE", rest.index(next(t for t in rest if _is(t, "SELECT")))) < 0:
            tail = " WHERE true" + tail
    return table, verb + " INTO " + render(rest, vars) + tail


def _delete(toks, vars):
    f = _find(toks, "FROM")
    if f == 1:
        table = _name(toks[2])
        after = toks[3] if len(toks) > 3 else None
        if after is not None and after[0] in ("w", "id") and not _is(after, "WHERE") and not _is(after, "LIMIT") \
                and not _is(after, "ORDER"):
            alias = _name(toks[4]) if _is(after, "AS") else _name(after)
            return table, f'DELETE FROM "{table}" WHERE rowid IN (SELECT "{alias}".rowid FROM ' + render(toks[2:], vars) + ")"
        if _find(toks, "LIMIT") >= 0 or _find(toks, "ORDER") >= 0:
            raise Unsupported("DELETE with ORDER BY or LIMIT")
        return table, render(toks, vars)
    # DELETE alias FROM t alias JOIN ...: the target table is the one the alias names
    alias, src = _name(toks[1]), toks[f + 1:]
    table = alias
    for j in range(len(src) - 1):
        n = _name(src[j])
        nxt = src[j + 1]
        if n and (_name(nxt) == alias and not _is(nxt, "ON") or _is(nxt, "AS") and j + 2 < len(src) and _name(src[j + 2]) == alias):
            table = n
            break
    return table, f'DELETE FROM "{table}" WHERE rowid IN (SELECT "{alias}".rowid FROM ' + render(src, vars) + ")"


def _update(toks, vars):
    i = 2 if _is(toks[1], "IGNORE") else 1
    table = _name(toks[i])
    s = _find(toks, "SET")
    between = toks[i + 1:s]
    joined = None
    j = next((x for x, t in enumerate(between) if _is(t, "JOIN")), -1)
    if j >= 0:
        # MySQL's UPDATE t a [INNER] JOIN u b ON c SET ... WHERE w is SQLite's UPDATE t AS a SET ...
        # FROM u AS b WHERE (c) AND (w): the same rows for an inner join; an outer join is not
        if any(_is(t, w) for t in between for w in ("LEFT", "RIGHT", "OUTER", "CROSS", "NATURAL", "USING")) \
                or sum(1 for t in between if _is(t, "JOIN")) > 1:
            raise Unsupported("UPDATE with an outer or several joins")
        head = [t for t in between[:j] if not _is(t, "INNER") and not _is(t, "AS")]
        on = next((x for x in range(j, len(between)) if _is(between[x], "ON")), -1)
        if on < 0:
            raise Unsupported("UPDATE with a join and no ON")
        joined = (between[j + 1:on], between[on + 1:])
        between = head
    elif ("op", ",") in between:
        raise Unsupported("UPDATE of several tables")
    alias = _name(between[-1]) if between and not _is(between[-1], "AS") else (
        _name(between[-1]) if between else None)
    if _find(toks, "LIMIT") >= 0 or _find(toks, "ORDER") >= 0:
        raise Unsupported("UPDATE with ORDER BY or LIMIT")
    w = _find(toks, "WHERE")
    sets = toks[s + 1:w if w >= 0 else len(toks)]
    fixed, j, d = [], 0, 0
    while j < len(sets):
        t = sets[j]
        if t == ("op", "("):
            d += 1
        elif t == ("op", ")"):
            d -= 1
        # a qualified target (c.col = ...) is written unqualified: SQLite's SET takes no qualifier
        if d == 0 and (j == 0 or sets[j - 1] == ("op", ",")) and j + 3 < len(sets) \
                and sets[j + 1] == ("op", ".") and sets[j + 3] == ("op", "="):
            fixed.append(sets[j + 2])
            j += 3
            continue
        fixed.append(t)
        j += 1
    text = f'UPDATE "{table}"' + (f' AS "{alias}"' if alias else "") + " SET " + render(fixed, vars)
    if joined:
        src, cond = joined
        src = [t for t in src if not _is(t, "AS")]
        text += " FROM " + render(src[:1], vars) + (" AS " + render(src[1:2], vars) if len(src) > 1 else "")
        text += " WHERE (" + render(cond, vars) + ")"
        if w >= 0:
            text += " AND (" + render(toks[w + 1:], vars) + ")"
    elif w >= 0:
        text += " WHERE " + render(toks[w + 1:], vars)
    return table, text


def translate(body, vars):
    """(kind, target table or None, payload) for one MySQL statement."""
    toks = tokens(body)
    if not toks or toks[0][0] != "w":
        return "other", None, None
    head = toks[0][1].upper()
    if head == "SET":
        return "set", None, toks
    if head in ("INSERT", "REPLACE"):
        table, sql = _insert(toks, head, vars)
        return "write", table, sql
    if head == "DELETE":
        table, sql = _delete(toks, vars)
        return "write", table, sql
    if head == "UPDATE":
        table, sql = _update(toks, vars)
        return "write", table, sql
    if head == "TRUNCATE":
        table = _name(toks[-1])
        return "write", table, f'DELETE FROM "{table}"'
    if head == "CREATE" and any(_is(t, "TABLE") for t in toks[1:4]):
        return "create", None, toks
    if head == "DROP" and any(_is(t, "TABLE") for t in toks[1:3]):
        return "drop", None, [_name(t) for t in toks[2:] if _name(t) and t[1].upper() not in
                              ("IF", "EXISTS", "TABLE", "TEMPORARY")]
    return "other", None, None


def _affinity(typ):
    if re.fullmatch(r"(tiny|small|medium|big)?int|bit|bool|boolean|year", typ, re.I):
        return "INTEGER"
    if re.fullmatch(r"float|double|decimal|real|numeric", typ, re.I):
        return "REAL"
    return "TEXT COLLATE NOCASE"   # MySQL's _ci collations compare text without case


def create_sql(toks, vars):
    """(name, SQLite CREATE TABLE, SELECT filling it or None) for MySQL's CREATE [TEMPORARY] TABLE
    [IF NOT EXISTS], with columns, AS / bare SELECT, or LIKE."""
    i, temp = 1, False
    while toks[i][0] == "w" and toks[i][1].upper() in ("TEMPORARY", "TABLE", "IF", "NOT", "EXISTS"):
        temp = temp or toks[i][1].upper() == "TEMPORARY"
        i += 1
    name, rest = _name(toks[i]), toks[i + 1:]
    kw = ("CREATE TEMP TABLE IF NOT EXISTS " if temp else "CREATE TABLE IF NOT EXISTS ") + f'"{name}"'
    if rest and _is(rest[0], "LIKE"):
        return name, kw + f' AS SELECT * FROM "{_name(rest[1])}" WHERE 0', None
    if rest and (_is(rest[0], "AS") or _is(rest[0], "SELECT")):
        return name, kw + " AS " + render(rest[1:] if _is(rest[0], "AS") else rest, vars), None
    if not rest or rest[0] != ("op", "("):
        raise Unsupported("a CREATE TABLE we cannot read")
    d, j = 0, 0
    for j, t in enumerate(rest):
        if t == ("op", "("):
            d += 1
        elif t == ("op", ")"):
            d -= 1
            if d == 0:
                break
    inner, after = rest[1:j], rest[j + 1:]
    parts, cur, d = [], [], 0
    for t in inner:
        if t == ("op", "("):
            d += 1
        elif t == ("op", ")"):
            d -= 1
        if t == ("op", ",") and d == 0:
            parts.append(cur)
            cur = []
        else:
            cur.append(t)
    parts.append(cur)
    cols, cons, indexes = [], [], []
    for p in parts:
        if not p:
            continue
        first = p[0][1].upper() if p[0][0] == "w" else None
        if first in ("PRIMARY", "UNIQUE"):
            k = next((x for x in range(len(p)) if p[x] == ("op", "(")), None)
            if k is not None:
                inside, depth = [], 0
                for t in p[k:]:
                    if t == ("op", "("):
                        depth += 1
                    elif t == ("op", ")"):
                        depth -= 1
                        if depth == 0:
                            break
                    elif depth == 1 and t[0] in ("w", "id"):
                        inside.append(t[1])    # a prefix length, (`name`(50)), is at depth 2
                cons.append(("PRIMARY KEY" if first == "PRIMARY" else "UNIQUE") + " (" + ", ".join(f'"{c}"' for c in inside) + ")")
            continue
        if first in ("KEY", "INDEX"):
            k = next((x for x in range(len(p)) if p[x] == ("op", "(")), None)
            if k is not None:
                inside, depth = [], 0
                for t in p[k:]:
                    if t == ("op", "("):
                        depth += 1
                    elif t == ("op", ")"):
                        depth -= 1
                        if depth == 0:
                            break
                    elif depth == 1 and t[0] in ("w", "id"):
                        inside.append(t[1])
                if inside:
                    indexes.append(inside)
            continue
        if first in ("CONSTRAINT", "FOREIGN", "FULLTEXT", "SPATIAL", "CHECK"):
            continue
        default = ""
        for x in range(len(p) - 1):
            if _is(p[x], "DEFAULT"):
                dv = p[x + 1]
                if dv[0] == "str":
                    default = " DEFAULT " + _sq(dv[1])
                elif dv[0] == "num":
                    default = " DEFAULT " + str(dv[1])
                elif dv == ("op", "-") and x + 2 < len(p):
                    default = " DEFAULT -" + str(p[x + 2][1])
                elif _is(dv, "NULL"):
                    default = " DEFAULT NULL"
        typ = p[1][1] if len(p) > 1 and p[1][0] == "w" else ""
        cols.append(f'"{p[0][1]}" {_affinity(typ)}{default}')
    sql = kw + " (" + ", ".join(cols + cons) + ")"
    # MySQL's secondary keys as SQLite indexes: WHERE clauses on them never scan the whole table
    sql += "".join(f'; CREATE INDEX IF NOT EXISTS "_i{n}_{name}" ON "{name}" (' + ", ".join(f'"{c}"' for c in ix) + ")"
                   for n, ix in enumerate(indexes))
    sel = None
    for x, t in enumerate(after):
        if _is(t, "AS"):
            sel = after[x + 1:]
            break
        if _is(t, "SELECT"):
            sel = after[x:]
            break
    return name, sql, (render(sel, vars) if sel else None)


# MySQL's functions SQLite lacks, as Python
def _concat(*a):
    return None if any(x is None for x in a) else "".join(str(x) for x in a)


def _if(c, a, b):
    return a if c not in (None, 0, "0", "", 0.0) else b


def _greatest(*a):
    return None if any(x is None for x in a) else max(a)


def _least(*a):
    return None if any(x is None for x in a) else min(a)


def _floor(x):
    return None if x is None else math.floor(x)


def _ceil(x):
    return None if x is None else math.ceil(x)


def _pow(a, b):
    return None if a is None or b is None else a ** b


def _concat_ws(sep, *a):
    return sep.join(str(x) for x in a if x is not None)


_FUNCS = (("CONCAT", -1, _concat), ("IF", 3, _if), ("GREATEST", -1, _greatest), ("LEAST", -1, _least),
          ("FLOOR", 1, _floor), ("CEIL", 1, _ceil), ("CEILING", 1, _ceil), ("POW", 2, _pow),
          ("POWER", 2, _pow), ("CONCAT_WS", -1, _concat_ws))

def writes_tracked(body):
    """The tracked table a statement writes, read from its head; None for any other."""
    m = re.match(r"\s*(?:INSERT|REPLACE)\s+(?:IGNORE\s+)?(?:INTO\s+)?`?(\w+)`?|\s*UPDATE\s+(?:IGNORE\s+)?`?(\w+)`?"
                 r"|\s*DELETE\s+FROM\s+`?(\w+)`?|\s*TRUNCATE\s+(?:TABLE\s+)?`?(\w+)`?", body, re.I)
    if m:
        t = next(g for g in m.groups() if g)
        return t if t in TRACKED else None
    m = re.match(r"\s*DELETE\s+(\w+)\s+FROM\s+(.{0,200})", body, re.I | re.S)
    if m:
        for t in TRACKED:
            if re.search(r"`?\b" + t + r"\b`?\s+(?:AS\s+)?`?" + m.group(1) + r"\b", m.group(2)):
                return t
    return None


class World:
    """An SQLite database of a dump's tables, replayed file by file."""

    def __init__(self, path=":memory:"):
        self.db = sqlite3.connect(path)
        self.db.execute("PRAGMA journal_mode=OFF")
        self.db.execute("PRAGMA synchronous=OFF")
        self.db.execute("PRAGMA recursive_triggers=OFF")
        for name, n, fn in _FUNCS:
            self.db.create_function(name, n, fn)
        self.vars = {}
        self.refused = []       # (file, line, error, statement head) on tables we read
        self.tables = {}        # name -> (columns, key)

    def schema(self, create_text):
        name, sql, _ = create_sql(tokens(create_text), {})
        self.db.executescript(sql.replace("CREATE TABLE IF NOT EXISTS", "CREATE TABLE", 1))
        info = list(self.db.execute(f'PRAGMA table_info("{name}")'))
        self.tables[name] = ([r[1] for r in info], [r[1] for r in sorted(info, key=lambda r: r[5]) if r[5]])
        return name

    def read_tables(self):
        """The tables an opened database file holds (a World made from one already built)."""
        for (name,) in list(self.db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")):
            if name.startswith("_"):
                continue
            info = list(self.db.execute(f'PRAGMA table_info("{name}")'))
            self.tables[name] = ([r[1] for r in info], [r[1] for r in sorted(info, key=lambda r: r[5]) if r[5]])

    def track(self):
        """Triggers keeping each tracked row's last writer and whether a marked file ever wrote it."""
        self.db.execute("CREATE TABLE IF NOT EXISTS _prov (tbl TEXT, k TEXT, w TEXT, t INTEGER, PRIMARY KEY (tbl, k))")
        self.db.execute("CREATE TABLE IF NOT EXISTS _cur (w TEXT, t INTEGER)")
        self.db.execute("DELETE FROM _cur")
        self.db.execute("INSERT INTO _cur VALUES ('', 0)")
        for name in TRACKED:
            if name not in self.tables:
                continue
            cols, key = self.tables[name]

            def k(p):
                return " || '|' || ".join(f'COALESCE({p}."{c}", \'\')' for c in key)
            used = list(dict.fromkeys(key + [c for c in TRACKED[name] if c in cols]))
            data = ", ".join(f'"{c}"' for c in used)
            changed = " OR ".join(f'OLD."{c}" IS NOT NEW."{c}"' for c in used)
            self.db.executescript(f"""
CREATE TRIGGER "_ins_{name}" AFTER INSERT ON "{name}" BEGIN
  DELETE FROM _prov WHERE tbl = '{name}' AND k = {k('NEW')};
  INSERT INTO _prov VALUES ('{name}', {k('NEW')}, (SELECT w FROM _cur), (SELECT t FROM _cur));
END;
CREATE TRIGGER "_upd_{name}" AFTER UPDATE OF {data} ON "{name}" WHEN {changed} BEGIN
  UPDATE _prov SET k = {k('NEW')}, w = (SELECT w FROM _cur), t = t | (SELECT t FROM _cur)
    WHERE tbl = '{name}' AND k = {k('OLD')};
  INSERT INTO _prov SELECT '{name}', {k('NEW')}, (SELECT w FROM _cur), (SELECT t FROM _cur)
    WHERE NOT EXISTS (SELECT 1 FROM _prov WHERE tbl = '{name}' AND k = {k('NEW')});
END;
CREATE TRIGGER "_del_{name}" AFTER DELETE ON "{name}" BEGIN
  DELETE FROM _prov WHERE tbl = '{name}' AND k = {k('OLD')};
END;""")

    def writer(self, w, taint):
        self.db.execute("UPDATE _cur SET w = ?, t = ?", (w, 1 if taint else 0))

    def apply(self, body, where):
        """Run one MySQL statement; where = (file, line) names it in a refusal."""
        try:
            kind, table, payload = translate(body, self.vars)
            if kind == "set":
                self._set(payload)
            elif kind == "write":
                self.db.execute(payload)
            elif kind == "create":
                name, sql, fill = create_sql(payload, self.vars)
                self.db.executescript(sql)
                if fill:
                    self.db.execute(f'INSERT INTO "{name}" ' + fill)
            elif kind == "drop":
                for n in payload:
                    if n not in self.tables:
                        self.db.execute(f'DROP TABLE IF EXISTS "{n}"')
        except (sqlite3.Error, Unsupported, IndexError, StopIteration) as e:
            t = writes_tracked(body)
            if t is not None:
                self.refused.append((where[0], where[1], f"{type(e).__name__}: {e}", t, body[:140]))

    def _set(self, toks):
        """SET @a := expr[, ...]; other SETs (MySQL's session settings) do nothing here."""
        i = 1
        while i < len(toks):
            if toks[i][0] != "var" or i + 1 >= len(toks) or toks[i + 1][1] not in (":=", "="):
                return
            name, i, d, j = toks[i][1], i + 2, 0, i + 2
            while j < len(toks):
                t = toks[j]
                if t == ("op", "("):
                    d += 1
                elif t == ("op", ")"):
                    d -= 1
                elif t == ("op", ",") and d == 0:
                    break
                j += 1
            try:
                row = self.db.execute("SELECT " + render(toks[i:j], self.vars)).fetchone()
                self.vars[name] = row[0] if row else None
            except (sqlite3.Error, Unsupported):
                self.vars.pop(name, None)
            i = j + 1

    def provenance(self, name):
        """{key text: (writer, ever marked)} of a tracked table."""
        return {k: (w, t) for k, w, t in self.db.execute("SELECT k, w, t FROM _prov WHERE tbl = ?", (name,))}

    def keytext(self, name, row):
        cols, key = self.tables[name]
        return "|".join("" if row[cols.index(c)] is None else str(row[cols.index(c)]) for c in key)


# ---- the dump ------------------------------------------------------------------------------------

_DUMPSTR = re.compile(r"'((?:[^'\\]|\\.)*)'")


def _dumpstr(m):
    s = m.group(1)
    return m.group(0) if "\\" not in s else _sq(_unquote("'" + s + "'"))


def load_dump(world, path, names=None):
    """Every table of the dump (or of names) into world; the `updates` table's file names."""
    applied, create = [], None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if create is not None:
                create.append(line)
                if line.startswith(")"):
                    world.schema("".join(create).rstrip().rstrip(";"))
                    create = None
                continue
            if line.startswith("CREATE TABLE `"):
                if names is None or line.split("`")[1] in names:
                    create = [line]
                continue
            if line.startswith("INSERT INTO `"):
                name = line.split("`")[1]
                if name == "updates":
                    applied.extend(m.group(1) for m in re.finditer(r"\('((?:[^'\\]|\\.)*)'", line))
                elif name in world.tables:
                    world.db.execute(_DUMPSTR.sub(_dumpstr, line.rstrip().rstrip(";")))
    world.db.commit()
    return applied
