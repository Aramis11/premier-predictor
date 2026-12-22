"""Descarga y parseo de datos de football-data.co.uk (Premier League = E0)."""
from __future__ import annotations

import csv
import io
import time
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

import warnings
warnings.filterwarnings("ignore", message="urllib3 v2")
import requests

BASE = "https://www.football-data.co.uk"
DATA_DIR = Path(__file__).parent / "data"
LEAGUE = "E0"


@dataclass
class Match:
    date: datetime
    home: str
    away: str
    hg: int | None = None  # goles local (None = no jugado)
    ag: int | None = None
    hxg: float | None = None
    axg: float | None = None
    odds: tuple[float, float, float] | None = None  # cuotas medias 1X2 pre-partido
    season: str = ""
    round: int | None = None  # jornada (gameweek de FPL)

    @property
    def played(self) -> bool:
        return self.hg is not None and self.ag is not None


def season_codes(n: int, current: str) -> list[str]:
    """'2627' -> ['2223','2324',...,'2627']"""
    start = int(current[:2])
    return [f"{y:02d}{y + 1:02d}" for y in range(start - n + 1, start + 1)]


def current_season_code(today: datetime | None = None) -> str:
    today = today or datetime.now()
    y = today.year % 100 if today.month >= 7 else (today.year - 1) % 100
    return f"{y:02d}{y + 1:02d}"


def _download(url: str, dest: Path, max_age_h: float) -> str:
    DATA_DIR.mkdir(exist_ok=True)
    if dest.exists() and (time.time() - dest.stat().st_mtime) < max_age_h * 3600:
        return dest.read_text(encoding="utf-8-sig", errors="replace")
    r = requests.get(url, timeout=30, headers={"User-Agent": "premier-predictor/0.1"})
    r.raise_for_status()
    text = r.content.decode("utf-8-sig", errors="replace")
    dest.write_text(text, encoding="utf-8")
    return text


def _parse_date(d: str, t: str | None) -> datetime:
    for fmt in ("%d/%m/%Y", "%d/%m/%y"):
        try:
            dt = datetime.strptime(d.strip(), fmt)
            break
        except ValueError:
            continue
    else:
        raise ValueError(f"fecha inválida: {d}")
    if t and ":" in t:
        hh, mm = t.strip().split(":")[:2]
        dt = dt.replace(hour=int(hh), minute=int(mm))
    return dt


def _f(row: dict, *keys: str) -> float | None:
    for k in keys:
        v = (row.get(k) or "").strip()
        if v:
            try:
                return float(v)
            except ValueError:
                pass
    return None


def _odds(row: dict) -> tuple[float, float, float] | None:
    for prefix in ("Avg", "B365", "PS"):
        h, d, a = _f(row, f"{prefix}H"), _f(row, f"{prefix}D"), _f(row, f"{prefix}A")
        if h and d and a:
            return (h, d, a)
    return None


def _rows(text: str):
    for row in csv.DictReader(io.StringIO(text)):
        if row.get("HomeTeam") and row.get("AwayTeam") and row.get("Date"):
            yield row


def load_results(seasons: list[str], current: str) -> list[Match]:
    matches: list[Match] = []
    for s in seasons:
        # la temporada actual se refresca cada 6 h; las pasadas no cambian
        max_age = 6 if s == current else 24 * 365
        text = _download(f"{BASE}/mmz4281/{s}/{LEAGUE}.csv", DATA_DIR / f"{LEAGUE}_{s}.csv", max_age)
        for row in _rows(text):
            hg, ag = _f(row, "FTHG"), _f(row, "FTAG")
            if hg is None or ag is None:
                continue
            matches.append(Match(
                date=_parse_date(row["Date"], row.get("Time")),
                home=row["HomeTeam"].strip(), away=row["AwayTeam"].strip(),
                hg=int(hg), ag=int(ag),
                hxg=_f(row, "HxG"), axg=_f(row, "AxG"),
                odds=_odds(row), season=s,
            ))
    matches.sort(key=lambda m: m.date)
    return matches


FPL = "https://fantasy.premierleague.com/api"
# nombres FPL -> nombres football-data
FPL_NAMES = {"Coventry City": "Coventry", "Hull City": "Hull", "Ipswich Town": "Ipswich",
             "Man Utd": "Man United", "Spurs": "Tottenham", "Nott'm Forest": "Nott'm Forest",
             "Leicester City": "Leicester", "Luton Town": "Luton", "Sheffield Utd": "Sheffield United",
             "Norwich City": "Norwich", "Wolves": "Wolves", "West Ham": "West Ham"}


def load_fixtures(played: list[Match] | None = None) -> list[Match]:
    """Calendario completo restante (API pública de Fantasy PL) + cuotas de football-data si existen."""
    odds = {(f.home, f.away): f.odds for f in _load_fd_fixtures()}
    done = {(m.home, m.away, m.season) for m in (played or [])}
    try:
        boot = requests.get(f"{FPL}/bootstrap-static/", timeout=30).json()
        fx = requests.get(f"{FPL}/fixtures/?future=1", timeout=30).json()
    except Exception as e:  # sin FPL: usamos solo los fixtures de football-data
        print(f"[aviso] FPL no disponible ({e}); usando fixtures.csv")
        return _load_fd_fixtures()
    names = {t["id"]: FPL_NAMES.get(t["name"], t["name"]) for t in boot["teams"]}
    season = current_season_code()
    out = []
    for f in fx:
        if f.get("finished") or not f.get("kickoff_time"):
            continue  # partidos aplazados sin fecha quedan fuera
        home, away = names[f["team_h"]], names[f["team_a"]]
        if (home, away, season) in done:
            continue
        utc = datetime.strptime(f["kickoff_time"], "%Y-%m-%dT%H:%M:%SZ")
        out.append(Match(date=utc, home=home, away=away, odds=odds.get((home, away)), season=season,
                         round=f.get("event")))
    out.sort(key=lambda m: m.date)
    return out


CREST = "https://resources.premierleague.com/premierleague/badges/100/t{code}.png"


def load_teams() -> dict[str, dict]:
    """Nombre (football-data) -> {abreviatura, URL del escudo}."""
    try:
        boot = requests.get(f"{FPL}/bootstrap-static/", timeout=30).json()
    except Exception:
        return {}
    return {FPL_NAMES.get(t["name"], t["name"]): {"short": t["short_name"], "crest": CREST.format(code=t["code"])}
            for t in boot["teams"]}


POSITIONS = {1: "POR", 2: "DEF", 3: "MED", 4: "DEL"}


def load_availability() -> dict:
    """Bajas y dudas de la próxima jornada según Fantasy PL.
    {"round": n, "teams": {equipo: {"teamXg": x, "players": [...]}}}"""
    try:
        boot = requests.get(f"{FPL}/bootstrap-static/", timeout=30).json()
    except Exception:
        return {"round": None, "teams": {}}
    nxt = next((e["id"] for e in boot["events"] if e.get("is_next")), None)
    names = {t["id"]: FPL_NAMES.get(t["name"], t["name"]) for t in boot["teams"]}
    teams: dict[str, dict] = {}
    for p in boot["elements"]:
        team = names[p["team"]]
        t = teams.setdefault(team, {"teamXg": 0.0, "players": []})
        xg = float(p.get("expected_goals") or 0)
        t["teamXg"] += xg
        chance = p.get("chance_of_playing_next_round")
        # 'u' = ya no está en el equipo (cedido/vendido): su ausencia ya la conoce el modelo
        if p["status"] in ("i", "s", "d") and (chance is None or chance < 100):
            t["players"].append({
                "name": p["web_name"], "position": POSITIONS.get(p["element_type"], ""),
                "status": {"i": "lesionado", "s": "sancionado", "d": "duda"}[p["status"]],
                "chance": 0 if chance is None else chance, "xg": round(xg, 2),
                "minutes": p.get("minutes", 0), "news": p.get("news", ""),
            })
    for t in teams.values():
        t["teamXg"] = round(t["teamXg"], 2)
        t["players"].sort(key=lambda x: (-x["xg"], -x["minutes"]))
    return {"round": nxt, "teams": teams}


def load_rounds() -> dict[tuple[str, str], int]:
    """(local, visitante) -> jornada, para todos los partidos de la temporada actual (FPL)."""
    try:
        boot = requests.get(f"{FPL}/bootstrap-static/", timeout=30).json()
        fx = requests.get(f"{FPL}/fixtures/", timeout=30).json()
    except Exception:
        return {}
    names = {t["id"]: FPL_NAMES.get(t["name"], t["name"]) for t in boot["teams"]}
    return {(names[f["team_h"]], names[f["team_a"]]): f["event"] for f in fx if f.get("event")}


def _load_fd_fixtures() -> list[Match]:
    text = _download(f"{BASE}/fixtures.csv", DATA_DIR / "fixtures.csv", 6)
    out = []
    for row in _rows(text):
        if row.get("Div", "").strip() != LEAGUE:
            continue
        out.append(Match(
            date=_parse_date(row["Date"], row.get("Time")),
            home=row["HomeTeam"].strip(), away=row["AwayTeam"].strip(),
            odds=_odds(row),
        ))
    out.sort(key=lambda m: m.date)
    return out
