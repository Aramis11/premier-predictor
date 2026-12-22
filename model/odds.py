"""Cuotas gratuitas de varias casas de apuestas.

Fuentes:
- football-data.co.uk/fixtures.csv (sin clave): 1X2 y más/menos 2,5 de ~7 casas, solo la jornada en curso.
- The Odds API (clave gratuita, 500 créditos/mes): 1X2 y totales de muchas casas, próximas 1-2 semanas.
  Pon la clave en la variable ODDS_API_KEY o en el archivo model/.odds_api_key.

Resultado por partido: {selección: {"best", "bestBook", "avg", "books": [{"name", "price"}]}}
con selecciones "1", "X", "2", "o15", "u15", "o25", "u25", "o35", "u35".
"""
from __future__ import annotations

import csv
import io
import json
import os
import re
import time
from collections import defaultdict
from pathlib import Path

import requests

from data import BASE, DATA_DIR, LEAGUE, _download, _parse_date

ODDS_API = "https://api.the-odds-api.com/v4/sports/soccer_epl/odds"
KEY_FILE = Path(__file__).parent / ".odds_api_key"
ODDS_API_CACHE_H = 6  # ~4 créditos por consulta → 4 consultas/día ≈ 480 créditos/mes (plan gratis: 500)
CACHE_FILE = Path(__file__).parent / "cache" / "odds_api.json"

FD_BOOKS = {"B365": "Bet365", "BW": "Bet&Win", "BV": "BetVictor", "PP": "Paddy Power", "SKB": "Sky Bet",
            "BFD": "Betfred", "BFE": "Betfair Exchange", "PS": "Pinnacle", "WH": "William Hill",
            "LB": "Ladbrokes", "CL": "Coral", "BMGM": "BetMGM"}

# Nombres de The Odds API -> football-data
ALIASES = {"manchester city": "Man City", "manchester united": "Man United", "tottenham hotspur": "Tottenham",
           "nottingham forest": "Nott'm Forest", "wolverhampton wanderers": "Wolves",
           "brighton and hove albion": "Brighton", "west ham united": "West Ham", "newcastle united": "Newcastle",
           "leeds united": "Leeds", "leicester city": "Leicester", "ipswich town": "Ipswich", "hull city": "Hull",
           "coventry city": "Coventry", "afc bournemouth": "Bournemouth", "sheffield united": "Sheffield United",
           "luton town": "Luton", "norwich city": "Norwich", "west bromwich albion": "West Brom"}


def _norm(name: str, known: set[str]) -> str:
    n = name.strip()
    if n in known:
        return n
    low = n.lower()
    if low in ALIASES:
        return ALIASES[low]
    simple = re.sub(r"\b(fc|afc|city|united|town|hotspur|albion)\b", "", low).strip()
    for k in known:
        if k.lower() == simple or k.lower().startswith(simple):
            return k
    return n


EXCHANGES = {"betfair", "matchbook", "smarkets", "betdaq"}  # bolsas: cobran comisión aparte


def _is_exchange(book: str) -> bool:
    b = book.lower()
    return "exchange" in b or b in EXCHANGES


def _add(acc: dict, sel: str, book: str, price: float | None):
    if price and price > 1.0:
        books = acc[sel]
        if not any(b["name"] == book for b in books):  # misma casa en dos fuentes: nos quedamos con la primera
            books.append({"name": book, "price": round(price, 3), "exchange": _is_exchange(book)})


def _from_football_data(acc_by_match: dict):
    text = _download(f"{BASE}/fixtures.csv", DATA_DIR / "fixtures.csv", 6)
    for row in csv.DictReader(io.StringIO(text)):
        if row.get("Div", "").strip() != LEAGUE:
            continue
        key = (row["HomeTeam"].strip(), row["AwayTeam"].strip())
        acc = acc_by_match[key]

        def f(col):
            try:
                return float(row.get(col) or "")
            except ValueError:
                return None

        for code, book in FD_BOOKS.items():
            for sel, suf in (("1", "H"), ("X", "D"), ("2", "A")):
                _add(acc, sel, book, f(f"{code}{suf}"))
        # más/menos 2,5 (football-data usa 'P' para Pinnacle en totales)
        for code, book in (("B365", "Bet365"), ("P", "Pinnacle"), ("BFE", "Betfair Exchange")):
            _add(acc, "o25", book, f(f"{code}>2.5"))
            _add(acc, "u25", book, f(f"{code}<2.5"))


def _api_key() -> str | None:
    key = os.environ.get("ODDS_API_KEY")
    if not key and KEY_FILE.exists():
        key = KEY_FILE.read_text().strip()
    return key or None


def _from_odds_api(acc_by_match: dict, known: set[str]) -> dict | None:
    key = _api_key()
    if not key:
        return None
    # La caché vive en el repositorio (cache/odds_api.json) para que GitHub Actions, que corre cada hora
    # en una máquina nueva, sepa cuándo fue la última consulta y solo gaste créditos cada ODDS_API_CACHE_H.
    cached = json.loads(CACHE_FILE.read_text()) if CACHE_FILE.exists() else None
    if cached and time.time() - cached.get("fetchedAt", 0) < ODDS_API_CACHE_H * 3600:
        events = cached["events"]
        quota = {"cached": True, "remaining": cached.get("remaining")}
    else:
        r = requests.get(ODDS_API, timeout=30, params={
            "apiKey": key, "regions": "uk,eu", "markets": "h2h,totals", "oddsFormat": "decimal"})
        if r.status_code != 200:
            print(f"[aviso] The Odds API respondió {r.status_code}: {r.text[:120]}")
            if not cached:
                return None
            events = cached["events"]  # mejor cuotas viejas que ninguna
            quota = {"cached": True, "remaining": cached.get("remaining")}
        else:
            events = r.json()
            remaining = r.headers.get("x-requests-remaining")
            CACHE_FILE.parent.mkdir(exist_ok=True)
            CACHE_FILE.write_text(json.dumps({"fetchedAt": time.time(), "remaining": remaining, "events": events}))
            quota = {"remaining": remaining}
    for ev in events:
        home, away = _norm(ev["home_team"], known), _norm(ev["away_team"], known)
        acc = acc_by_match[(home, away)]
        for bm in ev.get("bookmakers", []):
            book = bm.get("title") or bm.get("key")
            for mk in bm.get("markets", []):
                for o in mk.get("outcomes", []):
                    if mk["key"] == "h2h":
                        name = _norm(o["name"], known)
                        sel = "1" if name == home else "2" if name == away else "X" if o["name"] == "Draw" else None
                    elif mk["key"] == "totals" and o.get("point") in (1.5, 2.5, 3.5):
                        sel = ("o" if o["name"] == "Over" else "u") + str(o["point"]).replace(".", "")
                    else:
                        sel = None
                    if sel:
                        _add(acc, sel, book, o.get("price"))
    return quota


def collect(known_teams: set[str]) -> tuple[dict, dict]:
    """Devuelve ({(local, visitante): {selección: resumen}}, info de fuentes)."""
    raw: dict = defaultdict(lambda: defaultdict(list))
    _from_football_data(raw)
    api = _from_odds_api(raw, known_teams)
    out = {}
    for match, sels in raw.items():
        summary = {}
        for sel, books in sels.items():
            if not books:
                continue
            books.sort(key=lambda b: -b["price"])
            # las bolsas (exchange) cobran comisión aparte: no cuentan para la mejor cuota ni la media
            regular = [b for b in books if not b["exchange"]] or books
            prices = [b["price"] for b in regular]
            summary[sel] = {"best": regular[0]["price"], "bestBook": regular[0]["name"],
                            "avg": round(sum(prices) / len(prices), 3), "books": books}
        if summary:
            out[match] = summary
    info = {"footballData": True, "oddsApi": api is not None}
    if api and api.get("remaining"):
        info["oddsApiRemaining"] = api["remaining"]
    return out, info


def implied_from_summary(summary: dict | None) -> dict | None:
    """Probabilidad del mercado 1X2 (cuotas medias, sin margen)."""
    if not summary or not all(k in summary for k in ("1", "X", "2")):
        return None
    inv = [1 / summary[k]["avg"] for k in ("1", "X", "2")]
    s = sum(inv)
    return {"home": inv[0] / s, "draw": inv[1] / s, "away": inv[2] / s}
