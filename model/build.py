"""Genera output/predictions.json (lo que consume la app) y actualiza history/predictions_log.json."""
from __future__ import annotations

import json
import math
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import history
import odds as odds_mod
from data import (current_season_code, load_availability, load_fixtures, load_results, load_rounds, load_teams,
                  season_codes)
from models import DixonColes, Elo, implied_probs

OUT = Path(__file__).parent / "output" / "predictions.json"
# Ajustados con tune.py (walk-forward 2023/24–2026/27, 1.300 partidos)
XI = 0.0026          # decaimiento temporal: un partido de hace ~9 meses pesa la mitad
DRAW_BOOST = 0.10    # +10 % a los empates: el modelo los subestimaba en 3 de 4 temporadas
XG_WEIGHT = 0.5      # 50 % goles reales + 50 % xG (mejor resultado en backtest 2026/27)
MODEL_VERSION = 2    # al cambiar, el historial reconstruido se regenera con el modelo nuevo
ABSENCE_WEIGHT = 0.5 # fracción del xG de los ausentes que se descuenta (el sustituto cubre el resto)
ABSENCE_FLOOR = 0.75 # como mucho, el ataque baja un 25 %


def absence_effect(team: str, availability: dict) -> dict:
    """Bajas de un equipo y cuánto reducen su ataque (multiplicador)."""
    t = availability["teams"].get(team)
    if not t or not t["players"] or t["teamXg"] <= 0:
        return {"multiplier": 1.0, "xgShareMissing": 0.0, "players": (t or {}).get("players", [])}
    missing = sum(p["xg"] * (1 - p["chance"] / 100) for p in t["players"]) / t["teamXg"]
    mult = max(ABSENCE_FLOOR, 1 - ABSENCE_WEIGHT * missing)
    return {"multiplier": round(mult, 3), "xgShareMissing": round(missing, 3), "players": t["players"]}


def standings(matches) -> list[dict]:
    t = defaultdict(lambda: {"played": 0, "won": 0, "drawn": 0, "lost": 0, "gf": 0, "ga": 0, "form": []})
    for m in matches:
        for team, gf, ga in ((m.home, m.hg, m.ag), (m.away, m.ag, m.hg)):
            r = t[team]
            r["played"] += 1
            r["gf"] += gf
            r["ga"] += ga
            res = "W" if gf > ga else "D" if gf == ga else "L"
            r[{"W": "won", "D": "drawn", "L": "lost"}[res]] += 1
            r["form"].append(res)
    rows = []
    for team, r in t.items():
        rows.append({"team": team, **{k: v for k, v in r.items() if k != "form"},
                     "gd": r["gf"] - r["ga"], "points": 3 * r["won"] + r["drawn"],
                     "form": "".join(r["form"][-5:])})
    rows.sort(key=lambda r: (-r["points"], -r["gd"], -r["gf"], r["team"]))
    for i, r in enumerate(rows, 1):
        r["position"] = i
    return rows


def team_xg(matches) -> dict[str, dict]:
    """xG a favor/en contra por partido en la temporada (solo partidos con xG)."""
    acc = defaultdict(lambda: [0.0, 0.0, 0])
    for m in matches:
        if m.hxg is None or m.axg is None:
            continue
        for team, f, a in ((m.home, m.hxg, m.axg), (m.away, m.axg, m.hxg)):
            acc[team][0] += f
            acc[team][1] += a
            acc[team][2] += 1
    return {t: {"xgFor": round(f / n, 2), "xgAgainst": round(a / n, 2)} for t, (f, a, n) in acc.items() if n}


def iso_uk(dt: datetime) -> str:
    # football-data publica la hora del Reino Unido (sin zona); la app la interpreta como Europe/London
    return dt.strftime("%Y-%m-%dT%H:%M:00")


def main():
    now = datetime.now()
    now_utc = datetime.now(timezone.utc).replace(tzinfo=None)
    cur = current_season_code(now)
    results = load_results(season_codes(5, cur), cur)
    fixtures = load_fixtures(results)
    rounds = load_rounds()
    season_matches = [m for m in results if m.season == cur]
    teams = load_teams()
    known = {m.home for m in season_matches} | {m.away for m in season_matches}
    odds_map, odds_info = odds_mod.collect(known)
    markets = {k: odds_mod.implied_from_summary(v) for k, v in odds_map.items()}
    availability = load_availability()

    elo = Elo().fit(results)
    dc = DixonColes(xi=XI, xg_weight=XG_WEIGHT, draw_boost=DRAW_BOOST).fit(results, now)

    # --- historial: cerrar resultados, rellenar temporada si falta y registrar próxima jornada
    log = history.load()
    settled = history.settle(log, results, rounds)
    filled = history.backfill(log, results, cur, rounds, XI, XG_WEIGHT, DRAW_BOOST, MODEL_VERSION)
    if filled:
        history.settle(log, results, rounds)
    def absences_for(f):
        """Las bajas de Fantasy PL solo valen para la próxima jornada."""
        if f.round is None or f.round != availability["round"]:
            return None
        return {"home": absence_effect(f.home, availability), "away": absence_effect(f.away, availability)}

    def predict(f):
        a = absences_for(f)
        if not a:
            return dc.predict(f.home, f.away)
        return dc.predict(f.home, f.away, a["home"]["multiplier"], a["away"]["multiplier"])

    recorded = history.record_upcoming(log, fixtures, predict, now_utc, markets)
    history.save(log)

    upcoming = []
    for f in fixtures:
        upcoming.append({
            "id": f"{f.date:%Y%m%d}-{f.home}-{f.away}".replace(" ", "_"),
            "round": f.round,
            "kickoff": f.date.strftime("%Y-%m-%dT%H:%M:%SZ"),  # UTC
            "home": f.home, "away": f.away,
            "prediction": predict(f),
            "absences": absences_for(f),
            "market": markets.get((f.home, f.away)) or implied_probs(f.odds),
            "odds": odds_map.get((f.home, f.away)),
            "elo": {"home": round(elo.get(f.home)), "away": round(elo.get(f.away)),
                    "homeWinExpectancy": round(elo.expected(f.home, f.away), 4)},
        })

    table = standings(season_matches)
    pos = {r["team"]: r["position"] for r in table}
    xg = team_xg(season_matches)
    ratings = []
    for t in pos:
        ratings.append({"team": t, "elo": round(elo.get(t)), "eloHistory": elo.season_history(t, cur),
                        "position": pos[t], **dc.team_profile(t), **xg.get(t, {})})
    ratings.sort(key=lambda r: -r["elo"])
    for key, rev, name in (("goalsFor", True, "attackRank"), ("goalsAgainst", False, "defenceRank"),
                           ("elo", True, "eloRank")):
        for i, r in enumerate(sorted(ratings, key=lambda r: r[key], reverse=rev), 1):
            r[name] = i

    recent = [{"date": iso_uk(m.date), "home": m.home, "away": m.away, "homeGoals": m.hg, "awayGoals": m.ag,
               "xgHome": m.hxg, "xgAway": m.axg} for m in reversed(season_matches[-30:])]

    out = {
        "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "league": "Premier League",
        "season": f"20{cur[:2]}/{cur[2:]}",
        "model": {"name": "Dixon-Coles + xG", "xi": XI, "xgWeight": XG_WEIGHT, "drawBoost": DRAW_BOOST,
                  "version": MODEL_VERSION,
                  "matchesUsed": dc.n_matches, "matchesWithXg": dc.n_xg,
                  "firstSeason": f"20{season_codes(5, cur)[0][:2]}/{season_codes(5, cur)[0][2:]}",
                  "halfLifeDays": round(math.log(2) / XI),
                  "homeAdvantage": round(dc.home, 4), "rho": round(dc.rho, 4)},
        "teams": teams,
        "oddsSources": odds_info,
        "upcoming": upcoming,
        "standings": table,
        "ratings": ratings,
        "recent": recent,
        "tracking": history.summary(log, cur),
    }
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(json.dumps(out, ensure_ascii=False, indent=1))
    tr = out["tracking"]
    print(f"OK → {OUT}")
    print(f"  {len(upcoming)} próximos partidos | historial: +{recorded} registrados, {settled} cerrados, "
          f"{filled} rellenados | evaluados: {tr['model'] and tr['model']['matches']}")
    print(f"  cuotas: {sum(u['odds'] is not None for u in upcoming)} partidos con cuotas | fuentes {odds_info}")
    print(f"  modelo={tr['modelSameMatches']}  mercado={tr['market']}")


if __name__ == "__main__":
    main()
