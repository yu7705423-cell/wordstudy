#!/usr/bin/env python3
"""生成 App 内置的只读词典 WordStudy/Resources/dict.sqlite。

数据来源（版本钉死在下面的 commit，换版本改这里）：
  ECDICT                       MIT           查词、英文释义、词形变化
  KyleBing/english-vocabulary  BSD-3-Clause  词书、英美音标、词组、例句

用法：
  python3 scripts/build_dict.py                 下载源数据（缓存在 .cache/dict-src）并生成
  python3 scripts/build_dict.py --src DIR       DIR 下有 ecdict.csv 和 kb/*.jsonl 时直接用

只用 Python 标准库。
"""
import argparse
import csv
import hashlib
import json
import os
import re
import sqlite3
import sys
import urllib.parse
import urllib.request

ECDICT_REPO = "skywind3000/ECDICT"
ECDICT_SHA = "39cfb9672c0906b63569e0453c2e6abfb9ab182a"
KB_REPO = "KyleBing/english-vocabulary"
KB_SHA = "731240a848dca14e2cf17510f384312b788863c1"
KB_DIR = "full_line_jsonl/sentence/正序"

# (id, 显示名, 分组, 源文件名)。顺序就是 App 里词书列表的顺序。
BOOKS = [
    ("pep-g3", "人教小学三年级", "小学", "人教小学三年级"),
    ("pep-g4", "人教小学四年级", "小学", "人教小学四年级"),
    ("pep-g5", "人教小学五年级", "小学", "人教小学五年级"),
    ("pep-g6", "人教小学六年级", "小学", "人教小学六年级"),
    ("pep-g7", "人教初中七年级", "初中", "人教初中七年级"),
    ("pep-g8", "人教初中八年级", "初中", "人教初中八年级"),
    ("pep-g9", "人教初中九年级", "初中", "人教初中九年级"),
    ("fltrp-junior", "外研社初中", "初中", "外研社初中"),
    ("junior", "初中", "初中", "初中"),
    ("pep-senior", "人教高中", "高中", "人教高中"),
    ("bnu-senior", "北师高中", "高中", "北师高中"),
    ("senior", "高中", "高中", "高中"),
    ("cet4", "四级", "大学", "四级"),
    ("cet6", "六级", "大学", "六级"),
    ("kaoyan", "考研", "大学", "考研"),
    ("tem4", "专四", "英语专业", "专四"),
    ("tem8", "专八", "英语专业", "专八"),
    ("ielts", "雅思", "出国", "雅思"),
    ("toefl", "托福", "出国", "托福"),
    ("gre", "GRE", "出国", "GRE"),
    ("gmat", "GMAT", "出国", "GMAT"),
    ("sat", "SAT", "出国", "SAT"),
    ("business", "商务英语", "其他", "商务英语"),
]

WORD_RE = re.compile(r"^[A-Za-z][A-Za-z'\-. ]*$")
FREQ_KEEP = 60000  # ECDICT 里词频（BNC 或当代语料库）排在这之内的都收


def fetch(url, dest):
    if os.path.exists(dest) and os.path.getsize(dest) > 0:
        return dest
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    print("下载", url, file=sys.stderr)
    tmp = dest + ".part"
    with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as f:
        while chunk := r.read(1 << 20):
            f.write(chunk)
    os.replace(tmp, dest)
    return dest


def raw(repo, sha, path):
    return f"https://raw.githubusercontent.com/{repo}/{sha}/{urllib.parse.quote(path)}"


def get_sources(src):
    if src:
        return os.path.join(src, "ecdict.csv"), os.path.join(src, "kb")
    cache = os.path.join(os.path.dirname(__file__), "..", ".cache", "dict-src")
    ec = fetch(raw(ECDICT_REPO, ECDICT_SHA, "ecdict.csv"), os.path.join(cache, f"ecdict-{ECDICT_SHA[:8]}.csv"))
    kbdir = os.path.join(cache, f"kb-{KB_SHA[:8]}")
    for _, _, _, fname in BOOKS:
        fetch(raw(KB_REPO, KB_SHA, f"{KB_DIR}/{fname}.jsonl"), os.path.join(kbdir, f"{fname}.jsonl"))
    return ec, kbdir


def to_int(s):
    try:
        return int(s)
    except (TypeError, ValueError):
        return 0


def clean(s):
    return (s or "").strip()


def load_books(kbdir):
    """返回 ({book_id: [word...]}, {word_lower: 资料})。同一本书里重复的词只留第一次，例句合并去重。"""
    books, info = {}, {}
    for bid, _, _, fname in BOOKS:
        seen, words = set(), []
        with open(os.path.join(kbdir, f"{fname}.jsonl"), encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                d = json.loads(line)
                w = clean(d.get("word"))
                if not w or not WORD_RE.match(w):
                    continue
                k = w.lower()
                if k not in seen:
                    seen.add(k)
                    words.append(w)
                cur = info.setdefault(k, {"word": w, "us": "", "uk": "", "trans": [], "phrases": [], "sentences": []})
                cur["us"] = cur["us"] or clean(d.get("us"))
                cur["uk"] = cur["uk"] or clean(d.get("uk"))
                for key, src_key, fields in (
                    ("trans", "translations", ("type", "translation")),
                    ("phrases", "phrases", ("phrase", "translation")),
                    ("sentences", "sentences", ("sentence", "translation")),
                ):
                    have = {tuple(x) for x in cur[key]}
                    for item in d.get(src_key) or []:
                        t = tuple(clean(item.get(fld)) for fld in fields)
                        if t[1 if key == "trans" else 0] and t not in have:
                            have.add(t)
                            cur[key].append(list(t))
        books[bid] = words
    return books, info


def parse_exchange(ex):
    out = {}
    for part in (ex or "").split("/"):
        if ":" in part:
            k, v = part.split(":", 1)
            if v:
                out.setdefault(k, v)
    return out


def build(ecdict_csv, kbdir, out):
    books, info = load_books(kbdir)
    book_words = set(info)

    rows = {}
    with open(ecdict_csv, encoding="utf-8", newline="") as f:
        for r in csv.DictReader(f):
            w = clean(r["word"])
            if not w or not WORD_RE.match(w):
                continue
            k = w.lower()
            bnc, frq = to_int(r["bnc"]), to_int(r["frq"])
            keep = (
                k in book_words
                or clean(r["tag"])
                or (0 < bnc <= FREQ_KEEP)
                or (0 < frq <= FREQ_KEEP)
                or to_int(r["collins"]) > 0
                or to_int(r["oxford"]) > 0
            )
            if not keep:
                continue
            # 同一个词大小写不同（US / us）时，留词频更高或者全小写的那一条
            old = rows.get(k)
            if old and not (w == k and old["word"] != k):
                continue
            rows[k] = {
                "word": w,
                "phonetic": clean(r["phonetic"]),
                "definition": clean(r["definition"]).replace("\\n", "\n"),
                "translation": clean(r["translation"]).replace("\\n", "\n"),
                "pos": clean(r["pos"]),
                "collins": to_int(r["collins"]),
                "oxford": to_int(r["oxford"]),
                "tags": clean(r["tag"]),
                "bnc": bnc,
                "frq": frq,
                "exchange": clean(r["exchange"]),
            }

    # 词形还原表：变形 → 原形。来自原形的 p/d/i/3/r/t/s，以及变形自己的 0。
    infl = {}
    for k, r in rows.items():
        ex = parse_exchange(r["exchange"])
        for tag in ("p", "d", "i", "3", "r", "t", "s"):
            form = ex.get(tag)
            if form and form.lower() != k:
                infl.setdefault(form.lower(), r["word"])
    for k, r in rows.items():
        lemma = parse_exchange(r["exchange"]).get("0")
        if lemma and lemma.lower() != k and lemma.lower() in rows:
            infl[k] = rows[lemma.lower()]["word"]

    if os.path.exists(out):
        os.remove(out)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    db = sqlite3.connect(out)
    db.executescript(
        """
        PRAGMA page_size = 4096;
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE entry (
          word TEXT NOT NULL UNIQUE COLLATE NOCASE,
          phonetic TEXT NOT NULL, us TEXT NOT NULL, uk TEXT NOT NULL,
          translation TEXT NOT NULL, definition TEXT NOT NULL,
          pos TEXT NOT NULL, collins INTEGER NOT NULL, oxford INTEGER NOT NULL,
          tags TEXT NOT NULL, bnc INTEGER NOT NULL, frq INTEGER NOT NULL, exchange TEXT NOT NULL,
          book_trans TEXT NOT NULL, phrases TEXT NOT NULL, sentences TEXT NOT NULL
        );
        CREATE TABLE inflection (form TEXT PRIMARY KEY COLLATE NOCASE, lemma TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE book (id TEXT PRIMARY KEY, name TEXT NOT NULL, grp TEXT NOT NULL, ord INTEGER NOT NULL, count INTEGER NOT NULL) WITHOUT ROWID;
        CREATE TABLE book_word (book_id TEXT NOT NULL, ord INTEGER NOT NULL, word TEXT NOT NULL COLLATE NOCASE, PRIMARY KEY (book_id, ord)) WITHOUT ROWID;
        """
    )

    empty = {"word": "", "phonetic": "", "definition": "", "translation": "", "pos": "", "collins": 0,
             "oxford": 0, "tags": "", "bnc": 0, "frq": 0, "exchange": ""}
    keys = set(rows) | book_words
    batch = []
    for k in sorted(keys):
        r = rows.get(k) or dict(empty, word=info[k]["word"])
        b = info.get(k)
        batch.append((
            r["word"], r["phonetic"], b["us"] if b else "", b["uk"] if b else "",
            r["translation"], r["definition"], r["pos"], r["collins"], r["oxford"],
            r["tags"], r["bnc"], r["frq"], r["exchange"],
            json.dumps(b["trans"], ensure_ascii=False) if b else "[]",
            json.dumps(b["phrases"], ensure_ascii=False) if b else "[]",
            json.dumps(b["sentences"], ensure_ascii=False) if b else "[]",
        ))
    db.executemany("INSERT INTO entry (word, phonetic, us, uk, translation, definition, pos, collins, oxford, tags, bnc, frq, exchange, book_trans, phrases, sentences) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", batch)
    db.executemany("INSERT OR IGNORE INTO inflection VALUES (?,?)",
                   sorted(infl.items()))
    for i, (bid, name, grp, _) in enumerate(BOOKS):
        words = books[bid]
        db.execute("INSERT INTO book VALUES (?,?,?,?,?)", (bid, name, grp, i, len(words)))
        db.executemany("INSERT INTO book_word VALUES (?,?,?)", [(bid, j, w) for j, w in enumerate(words)])

    db.executemany("INSERT INTO meta VALUES (?,?)", [
        ("schema", "1"),
        ("ecdict", ECDICT_SHA),
        ("kyleBing", KB_SHA),
    ])
    db.commit()
    db.execute("VACUUM")
    db.close()

    h = hashlib.sha256(open(out, "rb").read()).hexdigest()[:12]
    print(f"词条 {len(keys)}，变形 {len(infl)}，词书 {len(BOOKS)}，"
          f"大小 {os.path.getsize(out) / 1e6:.1f} MB，sha256 {h}", file=sys.stderr)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "WordStudy", "Resources", "dict.sqlite"))
    a = ap.parse_args()
    ec, kb = get_sources(a.src)
    build(ec, kb, os.path.normpath(a.out))


if __name__ == "__main__":
    main()
