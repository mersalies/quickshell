#!/usr/bin/env python3
"""Бэкенд виджета «Планы» и календаря на панели: читает и пишет Obsidian-хранилище.

Источник истины — markdown-файлы хранилища, своей БД нет.

Откуда берутся пункты:
  * Ежедневник/Календари/*.md      — события Full Calendar (frontmatter date/startTime/completed/priority)
  * любая задача с `📅 ГГГГ-ММ-ДД` или `⏰ ГГГГ-ММ-ДД ЧЧ:ММ` в хранилище (формат Obsidian Tasks)
  * незакрытые задачи в дневниках Ежедневник/DD-MM-YYYY.md на сегодня и будущие дни
  * Ежедневник/LMS.md               — задания LMS ТПУ (stud.lms.tpu.ru), файл ведёт lms-sync
Дела и напоминания: задачи из Ежедневник/Дела.md.

Формат строки задачи (порядок как у плагина Tasks):
  - [ ] Текст ⏫ 🔁 every week ⏰ 2026-12-08 18:30 📅 2026-12-08 ✅ 2026-12-07
  приоритет: 🔺/⏫ срочно (красный), 🔼 средне (жёлтый), без значка/🔽 не важно (зелёный)
  🔁 — повтор (синтаксис Tasks), ⏰ — время напоминания (синтаксис плагина Reminder)

Ввод в виджете (хвостовые токены в любом порядке):
  @сегодня @завтра @послезавтра @12.12 @2026-12-12 @+3   — дата
  @18:30  или  @завтра 18:30                              — время напоминания
  !1 !2 !3                                                — приоритет
  ~день ~неделя ~месяц ~год ~будни ~пн,чт ~2недели ~3дня   — повтор

Команды (вывод — JSON):
  list | range <от> <до> | add <text> [ГГГГ-ММ-ДД — день по умолчанию] | toggle/delete <file> <line> <raw>
  edit <file> <line> <raw> <text> | priority <file> <line> <raw> <high|medium|low>
  open <file> | daily | notify [--dry] [--now "ГГГГ-ММ-ДД ЧЧ:ММ"] | pos <x> <y> [screen] [collapsed]
  set <ключ> <значение>             — настройка виджета; ключ может быть с точкой (cards.main),
                                      значение — JSON или строка (weekLayout: rows | columns)
  save '<json>'                     — создать/изменить дело из окна редактора: заголовок, дата, время,
                                      приоритет, повтор, комментарий и подпункты (см. cmd_save)

Подпункты и комментарии — строки с отступом под задачей (как вложенный список в Obsidian):
  - [ ] Задача 📅 2026-12-12
  	текст комментария
  	- [ ] подпункт
  lms-login                         — получить токен LMS ТПУ (спросит логин и пароль в терминале)
  lms-sync [--force]                — забрать задания из LMS в Ежедневник/LMS.md (не чаще раза в 30 мин)
  lms-logout                        — удалить сохранённый токен

<raw> — исходная строка; правка делается только если строка в файле совпадает,
иначе ищется такая же строка в файле, а если её нет — ошибка (файл изменили в Obsidian).
"""
import calendar
import html
import json
import os
import re
import subprocess
import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from urllib.parse import quote

VAULT = Path(os.environ.get("OBSIDIAN_VAULT", Path.home() / "obsidian" / "Заметки Обсидиан"))
DIARY = VAULT / "Ежедневник"
CALENDAR = DIARY / "Календари"
TODO_FILE = DIARY / "Дела.md"
LMS_FILE = DIARY / "LMS.md"
STATE_DIR = Path(__file__).resolve().parent.parent / "state"
STATE = STATE_DIR / "desktop-widget.json"
NOTIFIED = STATE_DIR / "notified.json"
LMS_STATE = STATE_DIR / "lms.json"      # токен LMS — только для владельца (0600), в git не идёт
LMS_SITE = os.environ.get("TPU_LMS_SITE", "https://stud.lms.tpu.ru")
LMS_EVERY_MIN = 30     # как часто синхронизировать LMS
LMS_KEEP_DONE = 14     # сколько дней держать сданные задания в LMS.md
HORIZON = 7            # дней вперёд в виджете
SUMMARY_HOUR = 8       # утренняя сводка — первый запуск после этого часа
EVENING_HOUR = 20      # вечером накануне — напоминание о завтрашнем важном
DEADLINE_HOURS = 2      # второе напоминание — за столько часов до дедлайна
BEFORE_MIN = 60        # за сколько минут предупреждать о событии со временем

SKIP_DIRS = {".obsidian", ".trash", ".git", ".cursor", "node_modules", "Templates"}
TASK_RE = re.compile(r"^(\s*[-*+] \[)([ xX/\-])(\]\s?)(.*)$")
DAILY_RE = re.compile(r"^(\d{2})-(\d{2})-(\d{4})\.md$")

# метаданные задачи
DUE_RE = re.compile(r"\s*📅\s*(\d{4}-\d{2}-\d{2})")
DONE_RE = re.compile(r"\s*✅\s*(\d{4}-\d{2}-\d{2})")
REMIND_RE = re.compile(r"\s*⏰\s*(\d{4}-\d{2}-\d{2})\s+(\d{1,2}:\d{2})")
END_RE = re.compile(r"\s*⌛\s*(\d{1,2}:\d{2})")   # до скольки (конец), ЧЧ:ММ
RECUR_RE = re.compile(r"\s*🔁\s*([^📅⏳🛫➕✅⏰⌛🔺⏫🔼🔽⏬🆔⛔]+)")
PRIO_RE = re.compile(r"\s*(🔺|⏫|🔼|🔽|⏬)️?")
OTHER_RE = re.compile(r"\s*(⏳|🛫|➕)\s*\d{4}-\d{2}-\d{2}")

PRIO_EMOJI = {"🔺": "high", "⏫": "high", "🔼": "medium", "🔽": "low", "⏬": "low"}
PRIO_WRITE = {"high": "⏫", "medium": "🔼", "low": ""}
PRIO_RANK = {"high": 3, "medium": 2, "low": 1}
PRIO_WORDS = {"high": "high", "срочно": "high", "высокий": "high", "1": "high",
              "medium": "medium", "средний": "medium", "2": "medium",
              "low": "low", "низкий": "low", "3": "low"}

WEEKDAYS_EN = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
WEEKDAYS_RU = ["пн", "вт", "ср", "чт", "пт", "сб", "вс"]
WDAY_RU_SHORT = WEEKDAYS_RU


def out(obj):
    print(json.dumps(obj, ensure_ascii=False))


def rel(p):
    return str(p.relative_to(VAULT))


def iter_md():
    for root, dirs, files in os.walk(VAULT):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for f in files:
            if f.endswith(".md") and not f.endswith(".excalidraw.md"):
                yield Path(root) / f


def read_lines(p):
    try:
        return p.read_text(encoding="utf-8").split("\n")
    except (OSError, UnicodeDecodeError):
        return []


def write(p, lines):
    tmp = p.with_suffix(p.suffix + ".tmp-widget")
    tmp.write_text("\n".join(lines), encoding="utf-8")
    os.replace(tmp, p)


def frontmatter(lines):
    if not lines or lines[0].strip() != "---":
        return {}, 0
    meta = {}
    for i, l in enumerate(lines[1:], 1):
        if l.strip() == "---":
            return meta, i
        if ":" in l and not l.startswith(" "):
            k, v = l.split(":", 1)
            meta[k.strip()] = v.strip().strip('"\'')
    return meta, 0


def parse_date(s):
    try:
        return datetime.strptime(s[:10], "%Y-%m-%d").date()
    except (ValueError, TypeError):
        return None


def vault_path(path):
    p = (VAULT / path).resolve()
    if VAULT.resolve() not in p.parents:
        raise SystemExit(out({"ok": False, "error": "путь вне хранилища"}))
    return p


# ---------- разбор задачи ----------

def split_task(text):
    """Текст задачи -> словарь: описание и метаданные по отдельности."""
    t = {"prio": None, "due": None, "remind": None, "end": None, "recur": None, "done": None, "other": []}
    m = END_RE.search(text)
    if m:
        t["end"] = m.group(1).zfill(5)
    m = PRIO_RE.search(text)
    if m:
        t["prio"] = PRIO_EMOJI[m.group(1)]
    m = DUE_RE.search(text)
    if m:
        t["due"] = m.group(1)
    m = REMIND_RE.search(text)
    if m:
        t["remind"] = (m.group(1), m.group(2).zfill(5))
    m = RECUR_RE.search(text)
    if m:
        t["recur"] = m.group(1).strip()
    m = DONE_RE.search(text)
    if m:
        t["done"] = m.group(1)
    t["other"] = [m.group(0).strip() for m in OTHER_RE.finditer(text)]
    desc = text
    for rx in (PRIO_RE, DUE_RE, REMIND_RE, END_RE, RECUR_RE, DONE_RE, OTHER_RE):
        desc = rx.sub("", desc)
    t["desc"] = re.sub(r"\s+", " ", desc).strip()
    return t


def build_task(prefix, state, close, t):
    """Собрать строку задачи в порядке плагина Tasks."""
    parts = [t["desc"]]
    if t["prio"] and PRIO_WRITE[t["prio"]]:
        parts.append(PRIO_WRITE[t["prio"]])
    if t["recur"]:
        parts.append(f"🔁 {t['recur']}")
    parts += t["other"]
    if t["remind"]:
        parts.append(f"⏰ {t['remind'][0]} {t['remind'][1]}")
    if t.get("end"):
        parts.append(f"⌛ {t['end']}")
    if t["due"]:
        parts.append(f"📅 {t['due']}")
    if t["done"]:
        parts.append(f"✅ {t['done']}")
    return f"{prefix}{state}{close}" + " ".join(p for p in parts if p)


MDLINK_RE = re.compile(r"\[([^\]]+)\]\((https?://[^)\s]+)\)")


def display_title(desc):
    t = re.sub(r"\[\[([^\]|]+\|)?([^\]]+)\]\]", r"\2", desc)  # [[ссылка|текст]] -> текст
    t = MDLINK_RE.sub(r"\1", t)                                    # [текст](https://…) -> текст
    return re.sub(r"\s+", " ", t).strip()


# ---------- повторы ----------

def add_months(d, n):
    m = d.month - 1 + n
    y, m = d.year + m // 12, m % 12 + 1
    return date(y, m, min(d.day, calendar.monthrange(y, m)[1]))


def next_date(d, rule):
    """Следующая дата по правилу Tasks: every day/week/month/year, every N ..., every weekday,
    every week on Monday, Friday / every monday. None — правило не понято."""
    r = rule.lower().replace("when done", "").strip()
    m = re.fullmatch(r"every\s*(\d+)?\s*(day|week|month|year)s?", r)
    if m:
        n = int(m.group(1) or 1)
        unit = m.group(2)
        if unit == "day":
            return d + timedelta(days=n)
        if unit == "week":
            return d + timedelta(weeks=n)
        if unit == "month":
            return add_months(d, n)
        return add_months(d, 12 * n)
    if r == "every weekday":
        nd = d + timedelta(days=1)
        while nd.weekday() > 4:
            nd += timedelta(days=1)
        return nd
    days = {i for i, w in enumerate(WEEKDAYS_EN) if w in r}
    if days and r.startswith("every"):
        nd = d + timedelta(days=1)
        while nd.weekday() not in days:
            nd += timedelta(days=1)
        return nd
    return None


RECUR_WORDS = {
    "день": "every day", "ежедневно": "every day", "каждый-день": "every day",
    "неделя": "every week", "неделю": "every week", "еженедельно": "every week",
    "месяц": "every month", "ежемесячно": "every month",
    "год": "every year", "ежегодно": "every year",
    "будни": "every weekday",
}


def parse_recur(tok):
    tok = tok.lower()
    if tok in RECUR_WORDS:
        return RECUR_WORDS[tok]
    m = re.fullmatch(r"(\d+)\s*(д|дн|дня|дней|нед|недели|недель|мес|месяца|месяцев|г|года|лет)", tok)
    if m:
        n, u = int(m.group(1)), m.group(2)
        unit = "days" if u.startswith("д") else "weeks" if u.startswith("н") else \
               "months" if u.startswith("м") else "years"
        return f"every {n} {unit}"
    days = [d for d in re.split(r"[,;]", tok) if d]
    if days and all(d in WEEKDAYS_RU for d in days):
        names = [WEEKDAYS_EN[WEEKDAYS_RU.index(d)].capitalize() for d in days]
        return "every week on " + ", ".join(names)
    return None


def recur_label(rule):
    if not rule:
        return ""
    r = rule.lower()
    for ru, en in RECUR_WORDS.items():
        if r == en:
            return {"every day": "каждый день", "every week": "каждую неделю", "every month": "каждый месяц",
                    "every year": "каждый год", "every weekday": "по будням"}[en]
    m = re.fullmatch(r"every (\d+) (day|week|month|year)s?", r)
    if m:
        return f"раз в {m.group(1)} " + {"day": "дн.", "week": "нед.", "month": "мес.", "year": "г."}[m.group(2)]
    days = [WEEKDAYS_RU[i] for i, w in enumerate(WEEKDAYS_EN) if w in r]
    if days:
        return "по " + ", ".join(days)
    return rule


# ---------- ввод ----------

def parse_day(tok):
    tok, today = tok.lower(), date.today()
    d = None
    words = {"сегодня": 0, "today": 0, "завтра": 1, "tomorrow": 1, "послезавтра": 2}
    if tok in words:
        d = today + timedelta(days=words[tok])
    elif re.fullmatch(r"\d{4}-\d{2}-\d{2}", tok):
        d = parse_date(tok)
    elif re.fullmatch(r"\d{1,2}\.\d{1,2}(\.\d{2,4})?", tok):
        parts = [int(x) for x in tok.split(".")]
        y = parts[2] if len(parts) == 3 else today.year
        if y < 100:
            y += 2000
        try:
            d = date(y, parts[1], parts[0])
            if len(parts) == 2 and d < today:
                d = date(y + 1, parts[1], parts[0])
        except ValueError:
            d = None
    elif re.fullmatch(r"\+\d+", tok):
        d = today + timedelta(days=int(tok[1:]))
    return d.isoformat() if d else None


def parse_time(tok):
    m = re.fullmatch(r"(\d{1,2}):(\d{2})", tok)  # только «:», иначе @10.12 спутается с датой
    if m and int(m.group(1)) < 24 and int(m.group(2)) < 60:
        return f"{int(m.group(1)):02d}:{m.group(2)}"
    return None


def parse_input(text, default_due=None):
    """'Позвонить @завтра 18:30 !1 ~неделя' -> desc + {due, time, prio, recur}."""
    text = text.strip()
    r = {"due": None, "time": None, "prio": None, "recur": None}
    while True:
        m = re.search(r"\s*!(\S+)$", text)
        if m and r["prio"] is None and PRIO_WORDS.get(m.group(1).lower()):
            r["prio"] = PRIO_WORDS[m.group(1).lower()]
            text = text[:m.start()].rstrip()
            continue
        m = re.search(r"\s*~(\S+)$", text)
        if m and r["recur"] is None and parse_recur(m.group(1)):
            r["recur"] = parse_recur(m.group(1))
            text = text[:m.start()].rstrip()
            continue
        m = re.search(r"\s*@(\S+)\s+(\d{1,2}:\d{2})$", text)  # @завтра 18:30
        if m and r["due"] is None and r["time"] is None and parse_day(m.group(1)) and parse_time(m.group(2)):
            r["due"], r["time"] = parse_day(m.group(1)), parse_time(m.group(2))
            text = text[:m.start()].rstrip()
            continue
        m = re.search(r"\s*@(\S+)$", text)
        if m:
            if r["time"] is None and parse_time(m.group(1)):
                r["time"] = parse_time(m.group(1))
                text = text[:m.start()].rstrip()
                continue
            if r["due"] is None and parse_day(m.group(1)):
                r["due"] = parse_day(m.group(1))
                text = text[:m.start()].rstrip()
                continue
        break
    if default_due and not r["due"]:  # день выбран в виджете/календаре, а @дата не указана
        r["due"] = default_due
    if r["time"] and not r["due"]:  # только время: сегодня, а если уже прошло — завтра
        now = datetime.now()
        d = now.date() if r["time"] > now.strftime("%H:%M") else now.date() + timedelta(days=1)
        r["due"] = d.isoformat()
    if r["recur"] and not r["due"]:  # повтору нужна дата, от которой считать
        r["due"] = date.today().isoformat()
    return text, r


# ---------- чтение ----------

def indent_of(line):
    ws = line[:len(line) - len(line.lstrip())]
    return ws.count("\t") * 4 + ws.count(" ")


def block_end(lines, i):
    """Конец блока задачи i: строки с отступом больше, чем у неё (пустые — если дальше блок продолжается)."""
    base = indent_of(lines[i])
    j = i + 1
    while j < len(lines):
        if lines[j].strip() == "":
            k = j
            while k < len(lines) and lines[k].strip() == "":
                k += 1
            if k < len(lines) and indent_of(lines[k]) > base:
                j = k
                continue
            break
        if indent_of(lines[j]) <= base:
            break
        j += 1
    return j


def children(lines, i, end):
    """Подпункты и комментарий из блока под задачей."""
    subs, note = [], []
    body = lines[i + 1:end]
    base = min((indent_of(l) for l in body if l.strip()), default=0)
    for k, l in enumerate(body, start=i + 1):
        t = TASK_RE.match(l)
        if t:
            info = split_task(t.group(4))
            subs.append({"text": display_title(info["desc"]), "desc": info["desc"],
                         "done": t.group(2) in "xX", "line": k, "raw": l})
        else:
            # снимаем общий отступ: табы считаем за 4 пробела
            expanded = l.replace("\t", "    ")
            note.append(expanded[base:] if l.strip() else "")
    while note and note[-1] == "":
        note.pop()
    return subs, "\n".join(note)


def template_titles():
    """Пункты-заглушки из шаблона дневника — их в виджете не показываем."""
    try:
        cfg = json.loads((VAULT / ".obsidian" / "daily-notes.json").read_text())
        tpl = VAULT / (cfg.get("template", "") + ".md")
        return {display_title(split_task(t.group(4))["desc"])
                for t in map(TASK_RE.match, read_lines(tpl)) if t}
    except (OSError, ValueError):
        return set()


def collect(first, last, overdue_from_explicit=True):
    """Все датированные пункты в [first, last] (+ просроченные явные 📅) и дела из Дела.md."""
    today = date.today()
    items, todos, seen = [], [], set()
    placeholders = template_titles()

    # 1. События календаря
    if CALENDAR.is_dir():
        for p in CALENDAR.rglob("*.md"):
            meta, _ = frontmatter(read_lines(p))
            d = parse_date(meta.get("date", ""))
            if not d or d < first or d > last:
                continue
            title = meta.get("title") or re.sub(r"^\d{4}-\d{2}-\d{2}\s*", "", p.stem)
            time = "" if meta.get("allDay") == "true" else meta.get("startTime", "")
            items.append({
                "kind": "event", "title": title, "date": d.isoformat(), "time": time,
                "done": meta.get("completed") == "true", "file": rel(p), "line": -1,
                "raw": "", "source": "Календарь", "recur": "",
                "end": "" if meta.get("allDay") == "true" else meta.get("endTime", ""),
                "priority": PRIO_WORDS.get(meta.get("priority", "").lower(), "low"),
            })

    # 2. Задачи с 📅/⏰ по всему хранилищу + 3. дневники
    for p in iter_md():
        m = DAILY_RE.match(p.name) if p.parent == DIARY else None
        daily = date(int(m.group(3)), int(m.group(2)), int(m.group(1))) if m else None
        is_todo = p == TODO_FILE
        lines = read_lines(p)
        parent_end = -1  # строки до этого индекса — подпункты предыдущей задачи
        for i, line in enumerate(lines):
            t = TASK_RE.match(line)
            if not t or t.group(2) == "-":  # отменённые пропускаем
                continue
            info = split_task(t.group(4))
            explicit = info["due"] or (info["remind"][0] if info["remind"] else None)
            is_child = i < parent_end
            if is_child and not explicit:  # подпункт без своей даты — показываем внутри родителя
                continue
            end = block_end(lines, i)
            subs, note = children(lines, i, end) if end > i + 1 else ([], "")
            if not is_child:
                parent_end = end
            title = display_title(info["desc"])
            if not title or (daily and title in placeholders):
                continue
            done = t.group(2) in "xX"
            due = parse_date(explicit) if explicit else daily
            time = ""
            if info["remind"] and (not due or info["remind"][0] == due.isoformat()):
                time = info["remind"][1]
            link = MDLINK_RE.search(info["desc"])
            source = "Дела" if is_todo else p.stem
            if p == LMS_FILE and " — " in title:  # «Задание — Курс»: курс показываем как источник
                title, course = title.split(" — ", 1)
                source = "LMS · " + course
            item = {
                "kind": "task", "title": title, "date": due.isoformat() if due else "",
                "time": time, "done": done, "file": rel(p), "line": i, "raw": line,
                "source": source, "priority": info["prio"] or "low",
                "recur": recur_label(info["recur"]),
                "remind": " ".join(info["remind"]) if info["remind"] else "",
                "end": info["end"] or "",
                "url": link.group(2) if link else "",
                "desc": info["desc"], "due": info["due"] or "", "recurRule": info["recur"] or "",
                "subs": subs, "note": note,
            }
            if is_todo and not is_child:
                todos.append(item)
            if not due:
                continue
            in_range = first <= due <= last
            overdue = overdue_from_explicit and not done and due < today and explicit is not None
            if daily and not explicit and due < today:  # старые дневники не тащим
                in_range = False
            if (in_range or overdue) and (item["file"], i) not in seen:
                seen.add((item["file"], i))
                items.append(item)

    items.sort(key=lambda x: (x["date"], -PRIO_RANK[x["priority"]], x["time"] or "99", x["title"]))
    return items, todos


def cmd_list():
    today = date.today()
    items, todos = collect(today, today + timedelta(days=HORIZON))
    deadlines = [x for x in items if not x["done"] or x["kind"] == "event"]
    open_t = sorted([t for t in todos if not t["done"]],
                    key=lambda x: (-PRIO_RANK[x["priority"]], x["date"] or "9999"))
    done_t = [t for t in todos if t["done"]][-5:]
    state = {}
    try:
        state = json.loads(STATE.read_text())
    except (OSError, ValueError):
        pass
    out({"ok": True, "today": today.isoformat(), "vault": VAULT.name,
         "todoFile": rel(TODO_FILE), "deadlines": deadlines, "todos": open_t + done_t, "state": state})


def cmd_range(first, last):
    """Для календаря на панели: по дням — число пунктов, максимальный приоритет и сами пункты."""
    f, l = parse_date(first), parse_date(last)
    if not f or not l:
        return out({"ok": False, "error": "даты в формате ГГГГ-ММ-ДД"})
    items, _ = collect(f, l, overdue_from_explicit=False)
    days = {}
    for it in items:
        d = days.setdefault(it["date"], {"open": 0, "done": 0, "priority": "", "items": []})
        d["done" if it["done"] else "open"] += 1
        if not it["done"] and PRIO_RANK[it["priority"]] > PRIO_RANK.get(d["priority"], 0):
            d["priority"] = it["priority"]
        d["items"].append(it)
    out({"ok": True, "days": days})


# ---------- запись ----------

def locate(path, line_no, raw):
    p = vault_path(path)
    lines = read_lines(p)
    if 0 <= line_no < len(lines) and lines[line_no] == raw:
        return p, lines, line_no
    matches = [i for i, l in enumerate(lines) if l == raw]
    if len(matches) == 1:
        return p, lines, matches[0]
    raise SystemExit(out({"ok": False, "error": "строка изменилась в Obsidian, обнови список"}))


def set_frontmatter(path, key, value_fn):
    p = vault_path(path)
    lines = read_lines(p)
    meta, end = frontmatter(lines)
    if not end:
        return out({"ok": False, "error": "нет frontmatter"})
    value = value_fn(meta.get(key, ""))
    for i in range(1, end):
        if lines[i].startswith(key + ":"):
            lines[i] = f"{key}: {value}"
            break
    else:
        lines.insert(end, f"{key}: {value}")
    write(p, lines)
    out({"ok": True})


def cmd_toggle(path, line_no, raw):
    line_no = int(line_no)
    if line_no < 0:  # событие календаря: completed в frontmatter
        return set_frontmatter(path, "completed", lambda v: "false" if v == "true" else "true")
    p, lines, i = locate(path, line_no, raw)
    t = TASK_RE.match(lines[i])
    info = split_task(t.group(4))
    today = date.today()
    end = block_end(lines, i)
    if t.group(2) in "xX":
        info["done"] = None
        lines[i] = build_task(t.group(1), " ", t.group(3), info)
        write(p, lines)
        return out({"ok": True})

    info["done"] = today.isoformat()
    done_line = build_task(t.group(1), "x", t.group(3), info)
    nxt = None
    if info["recur"]:
        base = parse_date(info["due"]) or parse_date(info["remind"][0] if info["remind"] else "") or today
        nd = next_date(base, info["recur"])
        if nd:
            delta = nd - base
            new = dict(info, done=None)
            if info["due"]:
                new["due"] = nd.isoformat()
            if info["remind"]:
                new["remind"] = ((parse_date(info["remind"][0]) + delta).isoformat(), info["remind"][1])
            if not info["due"] and not info["remind"]:
                new["due"] = nd.isoformat()
            nxt = build_task(t.group(1), " ", t.group(3), new)
    # как в Tasks (recurrenceOnNextLine = false): новая копия над выполненной.
    # Комментарий и подпункты переезжают в новую копию, подпункты снова не отмечены.
    if nxt:
        kids = []
        for l in lines[i + 1:end]:
            c = TASK_RE.match(l)
            if c:
                ci = split_task(c.group(4))
                ci["done"] = None
                l = build_task(c.group(1), " ", c.group(3), ci)
            kids.append(l)
        lines[i:end] = [nxt] + kids + [done_line]
    else:
        lines[i:i + 1] = [done_line]
    write(p, lines)
    out({"ok": True, "next": nxt is not None})


def cmd_delete(path, line_no, raw):
    p, lines, i = locate(path, int(line_no), raw)
    del lines[i:block_end(lines, i)]
    write(p, lines)
    out({"ok": True})


def cmd_edit(path, line_no, raw, text):
    p, lines, i = locate(path, int(line_no), raw)
    t = TASK_RE.match(lines[i])
    info = split_task(t.group(4))
    desc, r = parse_input(text)
    if not desc:
        return out({"ok": False, "error": "пустой текст"})
    info["desc"] = desc
    if r["prio"]:
        info["prio"] = r["prio"]
    if r["recur"]:
        info["recur"] = r["recur"]
    if r["due"]:
        info["due"] = r["due"]
    if r["time"]:
        info["remind"] = (r["due"] or info["due"] or date.today().isoformat(), r["time"])
    lines[i] = build_task(t.group(1), t.group(2), t.group(3), info)
    write(p, lines)
    out({"ok": True})


def todo_lines():
    if not TODO_FILE.exists():
        TODO_FILE.parent.mkdir(parents=True, exist_ok=True)
        TODO_FILE.write_text(
            "---\ntags:\n  - Todo\n---\n# Дела и напоминания\n\n"
            "Этот файл ведёт виджет на рабочем столе. Дедлайн: `📅 ГГГГ-ММ-ДД` в конце строки.\n\n",
            encoding="utf-8")
    lines = read_lines(TODO_FILE)
    while lines and lines[-1] == "":
        lines.pop()
    if lines and not TASK_RE.match(lines[-1]) and not lines[-1][:1].isspace():
        lines.append("")
    return lines


def cmd_add(text, default_date=""):
    desc, r = parse_input(text, parse_date(default_date) and default_date)
    if not desc:
        return out({"ok": False, "error": "пустой текст"})
    lines = todo_lines()
    info = {"desc": desc, "prio": r["prio"], "due": r["due"], "recur": r["recur"], "done": None,
            "other": [], "remind": (r["due"], r["time"]) if r["time"] else None}
    lines.append(build_task("- [", " ", "] ", info))
    lines.append("")
    write(TODO_FILE, lines)
    out({"ok": True})


def child_indent(lines, i, end):
    for l in lines[i + 1:end]:
        if l.strip():
            return l[:len(l) - len(l.lstrip())]
    parent = lines[i][:len(lines[i]) - len(lines[i].lstrip())]
    return parent + "\t"   # в Obsidian по умолчанию списки вкладываются табом


def cmd_save(payload):
    """Окно редактора. payload (JSON):
    {file?, line?, raw?  — если правим существующее; без них — новое дело в Дела.md
     title, date: "ГГГГ-ММ-ДД"|"", time: "ЧЧ:ММ"|"", prio: high|medium|low, recur: правило Tasks|"",
     note: "текст", subs: [{text, done, raw?}]}"""
    try:
        d = json.loads(payload)
    except ValueError:
        return out({"ok": False, "error": "битые данные редактора"})
    title = re.sub(r"\s+", " ", d.get("title", "")).strip()
    if not title:
        return out({"ok": False, "error": "нужен заголовок"})
    # в заголовке не должно быть полей Tasks — иначе они «прилипнут» к метаданным
    title = re.sub(r"[📅⏰⌛✅🔁⏳🛫➕🔺⏫🔼🔽⏬]", "", title).strip()
    due = d.get("date") or None
    if due and not parse_date(due):
        return out({"ok": False, "error": "дата в формате ГГГГ-ММ-ДД"})
    tm = parse_time(d.get("time", "")) if d.get("time") else None
    if d.get("time") and not tm:
        return out({"ok": False, "error": "время в формате ЧЧ:ММ"})
    end_t = parse_time(d.get("end", "")) if d.get("end") else None
    if d.get("end") and not end_t:
        return out({"ok": False, "error": "«до» в формате ЧЧ:ММ"})
    recur = (d.get("recur") or "").strip() or None
    if recur and not due and not tm:
        due = date.today().isoformat()
    prio = PRIO_WORDS.get(str(d.get("prio", "low")).lower(), "low")

    if d.get("file"):
        p, lines, i = locate(d["file"], int(d.get("line", -1)), d.get("raw", ""))
        t = TASK_RE.match(lines[i])
        prefix, state, close = t.group(1), t.group(2), t.group(3)
        info = split_task(t.group(4))
        end = block_end(lines, i)
    else:
        p, lines = TODO_FILE, todo_lines()
        prefix, state, close = "- [", " ", "] "
        info = {"desc": "", "prio": None, "due": None, "remind": None, "end": None, "recur": None, "done": None, "other": []}
        lines.append("")
        i = end = len(lines) - 1
        end = i + 1
    old_due, old_remind = info["due"], info["remind"]
    info.update(desc=title, prio=prio, recur=recur, due=due, end=end_t)
    if not tm:
        info["remind"] = None
    elif old_remind and old_remind[1] == tm and old_due == due:
        info["remind"] = old_remind           # напоминание на другой день — не трогаем
    else:
        info["remind"] = (due or date.today().isoformat(), tm)
    head = build_task(prefix, state, close, info)

    ind = child_indent(lines, i, end) if d.get("file") else "\t"
    kids = []
    for l in (d.get("note") or "").rstrip().split("\n"):
        kids.append(ind + l if l.strip() else "")
    while kids and kids[0] == "":
        kids.pop(0)
    for sub in d.get("subs", []):
        text = re.sub(r"\s+", " ", sub.get("text", "")).strip()
        if not text:
            continue
        raw = sub.get("raw")
        c = TASK_RE.match(raw) if raw else None
        if c:  # был такой подпункт: сохраняем его поля (📅, ✅…) и меняем только текст/галочку
            ci = split_task(c.group(4))
            if display_title(ci["desc"]) != text:
                ci["desc"] = text
            was = c.group(2) in "xX"
            if sub.get("done") and not was:
                ci["done"] = date.today().isoformat()
            if not sub.get("done"):
                ci["done"] = None
            kids.append(ind + build_task("- [", "x" if sub.get("done") else " ", "] ", ci))
        else:
            kids.append(f"{ind}- [{'x' if sub.get('done') else ' '}] {text}")
    lines[i:end] = [head] + kids
    if not d.get("file"):
        lines.append("")
    write(p, lines)
    out({"ok": True})


def cmd_priority(path, line_no, raw, level):
    level = PRIO_WORDS.get(level.lower())
    if not level:
        return out({"ok": False, "error": "приоритет: high/medium/low"})
    if int(line_no) < 0:  # событие календаря
        return set_frontmatter(path, "priority", lambda v: level)
    p, lines, i = locate(path, int(line_no), raw)
    t = TASK_RE.match(lines[i])
    info = split_task(t.group(4))
    info["prio"] = level
    lines[i] = build_task(t.group(1), t.group(2), t.group(3), info)
    write(p, lines)
    out({"ok": True})


# ---------- Obsidian ----------

def obsidian_url(path):
    f = path[:-3] if path.endswith(".md") else path
    return f"obsidian://open?vault={quote(VAULT.name, safe='')}&file={quote(f, safe='')}"


def launch(argv):
    subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)


def cmd_open(path):
    vault_path(path)
    launch(["xdg-open", obsidian_url(path)])
    out({"ok": True})


def cmd_daily():
    """Сегодняшний дневник: если есть — открыть, иначе Obsidian сам создаст его по шаблону."""
    name = date.today().strftime("%d-%m-%Y")
    if (DIARY / f"{name}.md").exists():
        launch(["xdg-open", obsidian_url(f"{DIARY.name}/{name}.md")])
    else:
        launch(["xdg-open", f"obsidian://daily?vault={quote(VAULT.name, safe='')}"])
    out({"ok": True})


# ---------- уведомления ----------

def notify(title, body, urgency="normal", url=None, dry=False):
    if dry:
        print(f"[{urgency}] {title} — {body}")
        return
    body = html.escape(body, quote=False)
    args = ["notify-send", "-a", "Планы", "-i", "x-office-calendar", "-u", urgency, title, body]
    if url:  # с кнопкой «Открыть»: ждём выбора в фоне, чтобы не держать скрипт
        script = 'a=$("$@" -A open=Открыть); [ "$a" = open ] && xdg-open "$URL"'
        subprocess.Popen(["sh", "-c", script, "sh"] + args, env=dict(os.environ, URL=url),
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    else:
        launch(args)


def cmd_notify(*args):
    """Запускается раз в минуту из Quickshell. Что уже отправлено — в state/notified.json."""
    dry = "--dry" in args
    now = datetime.now()
    if "--now" in args:
        now = datetime.strptime(args[args.index("--now") + 1], "%Y-%m-%d %H:%M")
    today = now.date()
    try:
        st = json.loads(NOTIFIED.read_text())
    except (OSError, ValueError):
        st = {}
    sent = st.get("sent", {})
    # чистим старые отметки
    sent = {k: v for k, v in sent.items() if v >= (today - timedelta(days=3)).isoformat()}

    items, _ = collect(today - timedelta(days=60), today + timedelta(days=2))
    items = [x for x in items if not x["done"]]

    def once(key, *a, **kw):
        if key in sent:
            return
        sent[key] = today.isoformat()
        notify(*a, dry=dry, **kw)

    def ident(it):
        return f"{it['file']}|{it['title']}|{it['date']}|{it['time']}"

    # 1. утренняя сводка
    if now.hour >= SUMMARY_HOUR and st.get("summary") != today.isoformat():
        st["summary"] = today.isoformat()
        todays = [x for x in items if x["date"] == today.isoformat()]
        overdue = [x for x in items if x["date"] < today.isoformat()]
        if todays or overdue:
            lines = []
            for x in todays[:8]:
                mark = {"high": "🔴", "medium": "🟡"}.get(x["priority"], "🟢")
                lines.append(f"{mark} {x['title']}" + (f" — {x['time']}" if x["time"] else ""))
            if len(todays) > 8:
                lines.append(f"…и ещё {len(todays) - 8}")
            if overdue:
                lines.append(f"⚠ Просрочено: {len(overdue)}")
            high = sum(1 for x in todays if x["priority"] == "high")
            head = f"Сегодня {len(todays)} " + ("дело" if len(todays) == 1 else "дела" if 1 < len(todays) < 5 else "дел")
            if high:
                head += f", срочных {high}"
            if not todays:
                head = "На сегодня планов нет"
            notify(head, "\n".join(lines), "critical" if high or overdue else "normal",
                   obsidian_url(f"{DIARY.name}/{today.strftime('%d-%m-%Y')}.md"), dry)

    for it in items:
        d = parse_date(it["date"])
        if not d:
            continue
        url = it.get("url") or obsidian_url(it["file"])
        urg = "critical" if it["priority"] == "high" else "normal"
        # 2. со временем: за час и в момент (для ⏰ и событий)
        if it["time"]:
            at = datetime.combine(d, datetime.strptime(it["time"], "%H:%M").time())
            if at - timedelta(minutes=BEFORE_MIN) <= now < at and it["kind"] == "event":
                once("h:" + ident(it), f"Через {int((at - now).seconds / 60) + 1} мин: {it['title']}",
                     f"в {it['time']}", urg, url)
            if at <= now < at + timedelta(minutes=30):
                once("at:" + ident(it), f"⏰ {it['title']}", "Сейчас" + (f" · {it['recur']}" if it["recur"] else ""),
                     urg, url)
        # 2б. дедлайн: за сутки и за DEADLINE_HOURS часа (конец — «до», иначе время; без времени — конец дня)
        if not it["done"]:
            dl_t = it.get("end") or it["time"]
            dl = datetime.combine(d, datetime.strptime(dl_t, "%H:%M").time()) if dl_t \
                else datetime.combine(d, datetime.min.time()) + timedelta(days=1)
            when = f"до {dl_t}" if dl_t else "сегодня"
            if dl - timedelta(hours=DEADLINE_HOURS) <= now < dl and dl_t:
                once("dl2:" + ident(it), f"Через {max(1, int((dl - now).total_seconds() // 60 + 1))} мин дедлайн: {it['title']}",
                     f"{when}", "critical", url)
            else:
                start = dl - timedelta(hours=24) if dl_t else \
                    datetime.combine(d - timedelta(days=1), datetime.min.time()) + timedelta(hours=EVENING_HOUR)
                if start <= now < (dl - timedelta(hours=DEADLINE_HOURS) if dl_t else dl):
                    once("dl24:" + ident(it), f"Завтра дедлайн: {it['title']}" if d > today else f"Сегодня дедлайн: {it['title']}",
                         f"до {dl_t}" if dl_t else d.strftime("%d.%m"), urg, url)
        # 3. вечером накануне — о завтрашних событиях и срочных задачах
        if d == today + timedelta(days=1) and now.hour >= EVENING_HOUR and \
                it["kind"] == "event":
            once("eve:" + ident(it), f"Завтра: {it['title']}",
                 f"в {it['time']}" if it["time"] else "на завтра", urg, url)

    st["sent"] = sent
    if not dry:
        NOTIFIED.parent.mkdir(parents=True, exist_ok=True)
        NOTIFIED.write_text(json.dumps(st, ensure_ascii=False))
    out({"ok": True})


def cmd_pos(x, y, screen="", collapsed=""):
    STATE.parent.mkdir(parents=True, exist_ok=True)
    try:
        st = json.loads(STATE.read_text())
    except (OSError, ValueError):
        st = {}
    st.update({"x": int(float(x)), "y": int(float(y))})
    if screen:
        st["screen"] = screen
    if collapsed:
        st["collapsed"] = collapsed == "true"
    STATE.write_text(json.dumps(st, ensure_ascii=False))
    out({"ok": True})


def cmd_set(key, value):
    """Сохранить настройку виджета (например, weekLayout = rows|columns)."""
    STATE.parent.mkdir(parents=True, exist_ok=True)
    try:
        st = json.loads(STATE.read_text())
    except (OSError, ValueError):
        st = {}
    try:
        value = json.loads(value)
    except ValueError:
        pass  # обычная строка
    node = st
    *path_, last = key.split(".")
    for k in path_:
        if not isinstance(node.get(k), dict):
            node[k] = {}
        node = node[k]
    node[last] = value
    STATE.write_text(json.dumps(st, ensure_ascii=False))
    out({"ok": True})


# ---------- LMS ТПУ (Moodle) ----------
# Токен мобильного API Moodle получается один раз командой lms-login, пароль нигде не хранится.
# Синхронизация берёт «события, требующие действия» (core_calendar_get_action_events_by_timesort):
# Moodle сам убирает оттуда сданные задания, поэтому пропавшее из выдачи считаем сданным.

def lms_state():
    try:
        return json.loads(LMS_STATE.read_text())
    except (OSError, ValueError):
        return {}


def lms_save(st):
    LMS_STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = LMS_STATE.with_suffix(".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(st, f, ensure_ascii=False)
    os.replace(tmp, LMS_STATE)


def lms_flatten(args, prefix=""):
    """{'a': [1, {'b': 2}]} -> [('a[0]', 1), ('a[1][b]', 2)] — так Moodle REST ждёт параметры."""
    out_ = []
    for k, v in (args.items() if isinstance(args, dict) else enumerate(args)):
        key = f"{prefix}[{k}]" if prefix else str(k)
        if isinstance(v, (dict, list)):
            out_ += lms_flatten(v, key)
        else:
            out_.append((key, str(int(v)) if isinstance(v, bool) else str(v)))
    return out_


def lms_post(url, fields, timeout=40):
    from urllib.parse import urlencode
    from urllib.request import Request, urlopen
    req = Request(url, data=urlencode(fields).encode(),
                  headers={"User-Agent": "MoodleMobile", "Accept": "application/json"})
    with urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8"))


class LmsError(Exception):
    pass


def lms_call(st, fn, **args):
    data = lms_post(f"{st['site']}/webservice/rest/server.php",
                    [("wstoken", st["token"]), ("wsfunction", fn),
                     ("moodlewsrestformat", "json")] + lms_flatten(args))
    if isinstance(data, dict) and data.get("exception"):
        raise LmsError(f"{data.get('errorcode', '')}: {data.get('message', '')}")
    return data


def cmd_lms_login():
    import getpass
    site = LMS_SITE.rstrip("/")
    print(f"Вход в {site} — логин и пароль уходят только на этот сайт, сохраняется лишь токен.",
          file=sys.stderr)
    user = input("Логин: ").strip()
    pwd = getpass.getpass("Пароль: ")
    try:
        r = lms_post(f"{site}/login/token.php",
                     {"username": user, "password": pwd, "service": "moodle_mobile_app"})
    except Exception as e:  # noqa: BLE001 — показываем любую сетевую ошибку как есть
        out({"ok": False, "error": f"сайт не ответил: {e}"})
        sys.exit(1)
    if not r.get("token"):
        out({"ok": False, "error": r.get("error") or r.get("errorcode") or "токен не выдан"})
        sys.exit(1)
    st = {"site": site, "token": r["token"]}
    try:
        info = lms_call(st, "core_webservice_get_site_info")
        st.update(userid=info.get("userid"), fullname=info.get("fullname", ""))
    except Exception:  # noqa: BLE001
        pass
    lms_save(st)
    print(f"Готово{', ' + st['fullname'] if st.get('fullname') else ''}. Токен: {LMS_STATE}",
          file=sys.stderr)
    cmd_lms_sync("--force")


def cmd_lms_logout():
    try:
        LMS_STATE.unlink()
    except FileNotFoundError:
        pass
    out({"ok": True})


def lms_clean(s):
    s = html.unescape(re.sub(r"<[^>]+>", "", s or ""))
    s = re.sub(r"[\[\]📅⏰✅🔁⏳🛫➕🔺⏫🔼🔽⏬]", "", s)   # не ломаем ссылку и поля Tasks
    return re.sub(r"\s+", " ", s).strip()


def lms_fetch(st, now):
    """Все незакрытые задания: 60 дней назад (просрочка) … 120 дней вперёд."""
    events, after = [], 0
    for _ in range(10):
        args = {"timesortfrom": int((now - timedelta(days=60)).timestamp()),
                "timesortto": int((now + timedelta(days=120)).timestamp()), "limitnum": 50}
        if after:
            args["aftereventid"] = after
        page = lms_call(st, "core_calendar_get_action_events_by_timesort", **args).get("events", [])
        events += page
        if len(page) < 50:
            break
        after = page[-1]["id"]
    tasks = {}
    for e in events:
        url = e.get("url") or f"{st['site']}/calendar/view.php?view=day&time={e.get('timesort')}"
        when = datetime.fromtimestamp(e.get("timesort") or e.get("timestart"))
        name = lms_clean(e.get("activityname") or e.get("name"))
        course = lms_clean((e.get("course") or {}).get("fullname", ""))
        if url not in tasks or when < tasks[url]["when"]:
            tasks[url] = {"url": url, "when": when, "name": name or "Задание", "course": course}
    return tasks


def lms_line(t, prio="🔼"):
    hm = t["when"].strftime("%H:%M")
    title = f"[{t['name']}]({t['url']})" + ("" if hm in ("23:59", "00:00") else f" до {hm}")
    if t["course"]:
        title += f" — {t['course']}"
    return f"- [ ] {title} {prio} 📅 {t['when'].date().isoformat()}".replace("  ", " ")


def cmd_lms_sync(*args):
    st = lms_state()
    if not st.get("token"):
        out({"ok": True, "skipped": "нет токена — выполните lms-login"})
        return
    now = datetime.now()
    last = st.get("last_sync")
    if "--force" not in args and last and \
            now - datetime.fromisoformat(last) < timedelta(minutes=LMS_EVERY_MIN):
        out({"ok": True, "skipped": "рано"})
        return
    try:
        tasks = lms_fetch(st, now)
    except LmsError as e:
        repeat = st.get("error") == str(e)
        st["error"] = str(e)
        lms_save(st)
        if "invalidtoken" in str(e) and not repeat:
            notify("LMS ТПУ: токен недействителен", "Выполните obsidian-tasks.py lms-login", "normal")
        out({"ok": False, "error": str(e)})
        return
    except Exception as e:  # noqa: BLE001 — сайт недоступен: файл не трогаем, попробуем позже
        out({"ok": False, "error": f"сайт не ответил: {e}"})
        return

    first_run = not LMS_FILE.exists()
    lines = read_lines(LMS_FILE) if not first_run else \
        ["# LMS ТПУ", "", "Задания из stud.lms.tpu.ru — файл обновляет виджет «Планы».",
         "Галочки, приоритеты и свои строки здесь можно менять: синхронизация их не трогает.", ""]
    today = date.today()
    seen, added, closed, moved = set(), [], 0, 0
    keep = []
    for line in lines:
        m = TASK_RE.match(line)
        link = MDLINK_RE.search(line) if m else None
        if not (m and link and (link.group(2).startswith(st["site"]) or link.group(2) in tasks)):
            keep.append(line)
            continue
        url = link.group(2)
        info = split_task(m.group(4))
        if url in seen:      # дубль — выкидываем
            continue
        seen.add(url)
        t = tasks.get(url)
        if m.group(2) in "xX":
            if info["done"] and parse_date(info["done"]) and \
                    parse_date(info["done"]) < today - timedelta(days=LMS_KEEP_DONE):
                continue     # давно сдано — убираем
        elif t is None:      # пропало из «требует действия» — значит сдано
            info["done"] = today.isoformat()
            line = build_task(m.group(1), "x", m.group(3), info)
            closed += 1
        elif info["due"] != t["when"].date().isoformat():
            info["due"] = t["when"].date().isoformat()  # срок перенесли
            line = build_task(m.group(1), m.group(2), m.group(3), info)
            moved += 1
        keep.append(line)
    while keep and keep[-1] == "":
        keep.pop()
    for url, t in sorted(tasks.items(), key=lambda kv: kv[1]["when"]):
        if url not in seen:
            keep.append(lms_line(t))
            added.append(t)
    if added or closed or moved or first_run:
        LMS_FILE.parent.mkdir(parents=True, exist_ok=True)
        write(LMS_FILE, keep + [""])
    if added and not first_run:
        for t in added[:5]:
            notify(f"Новое задание: {t['name']}",
                   f"{t['course']}\nСрок: {t['when'].strftime('%d.%m %H:%M')}", "normal", t["url"])
        if len(added) > 5:
            notify("LMS ТПУ", f"…и ещё {len(added) - 5} новых заданий", "normal")
    elif added:
        notify("LMS ТПУ подключена", f"Загружено заданий: {len(added)}", "normal",
               obsidian_url(rel(LMS_FILE)))
    st["last_sync"] = now.isoformat(timespec="seconds")
    st.pop("error", None)
    lms_save(st)
    out({"ok": True, "added": len(added), "closed": closed, "moved": moved, "open": len(tasks)})


if __name__ == "__main__":
    cmds = {"list": cmd_list, "range": cmd_range, "toggle": cmd_toggle, "delete": cmd_delete,
            "edit": cmd_edit, "add": cmd_add, "priority": cmd_priority, "open": cmd_open,
            "daily": cmd_daily, "notify": cmd_notify, "pos": cmd_pos, "set": cmd_set, "save": cmd_save,
            "lms-login": cmd_lms_login, "lms-sync": cmd_lms_sync, "lms-logout": cmd_lms_logout}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        out({"ok": False, "error": "команды: " + ", ".join(cmds)})
        sys.exit(1)
    try:
        cmds[sys.argv[1]](*sys.argv[2:])
    except TypeError as e:
        out({"ok": False, "error": str(e)})
        sys.exit(1)
