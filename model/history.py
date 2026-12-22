"""Registro de predicciones antes de cada jornada y evaluación contra los resultados reales.

history/predictions_log.json guarda, por partido, la última predicción hecha ANTES del pitazo inicial.
Cuando el resultado aparece en football-data, la entrada se cierra y deja de modificarse.
"""
from __future__ import annotations

import json
import math
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

from data import Match
from models import DixonColes, implied_probs, market_hit

LOG = Path(__file__).parent / "history" / "predictions_log.json"
HORIZON_DAYS = 8  # registramos partidos de la próxima jornada (aprox.)
OUTCOMES = ("home", "draw", "away")


def match_id(season: str, home: str, away: str) -> str:
    return f"{season}-{home}-{away}".replace(" ", "_")


def load() -> dict:
    if LOG.exists():
        return json.loads(LOG.read_text())
    return {"entries": {}}


def save(log: dict) -> None:
    LOG.parent.mkdir(exist_ok=True)
    LOG.write_text(json.dumps(log, ensure_ascii=False, indent=1, sort_keys=True))


def _snapshot(p: dict) -> dict:
    top = p["topScores"][0]
    return {k: round(p[k], 4) for k in ("home", "draw", "away", "xgHome", "xgAway", "over25", "btts")} | {
        "topScore": {"home": top["home"], "away": top["away"], "p": round(top["p"], 4)},
        "markets": p["markets"], "suggested": p.get("suggested")}


def _entry(m: Match, p: dict, market: dict | None, source: str, round_: int | None) -> dict:
    return {
        "season": m.season, "round": round_, "home": m.home, "away": m.away,
        "kickoff": m.date.strftime("%Y-%m-%dT%H:%M:%SZ") if source == "live" else m.date.strftime("%Y-%m-%dT%H:%M:00"),
        "prediction": _snapshot(p), "market": market, "source": source,
        "loggedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "result": None,
    }


def record_upcoming(log: dict, fixtures: list[Match], predict, now_utc: datetime,
                    markets: dict | None = None) -> int:
    """predict(fixture) -> predicción (la misma que ve la app, con ajuste por bajas incluido)."""
    """Guarda/actualiza la predicción de los partidos que empiezan en los próximos días."""
    n = 0
    for f in fixtures:
        if not (now_utc < f.date <= now_utc + timedelta(days=HORIZON_DAYS)):
            continue
        mid = match_id(f.season, f.home, f.away)
        old = log["entries"].get(mid)
        if old and old.get("result"):
            continue
        market = (markets or {}).get((f.home, f.away)) or implied_probs(f.odds)
        e = _entry(f, predict(f), market, "live", f.round)
        if old and not e["market"]:
            e["market"] = old.get("market")  # conserva cuotas registradas antes
        log["entries"][mid] = e
        n += 1
    return n


def backfill(log: dict, results: list[Match], season: str, rounds: dict, xi: float, xg_weight: float,
             draw_boost: float = 0.0, version: int = 1) -> int:
    """Rellena la temporada actual con predicciones walk-forward (solo datos previos a cada semana).
    Quedan marcadas como source='backfill' para distinguirlas de las registradas en vivo."""
    # migración: entradas reconstruidas con un formato viejo (sin mercados) se regeneran
    # Solo se regeneran las reconstruidas; las guardadas en vivo antes del partido nunca se tocan.
    for mid in [k for k, e in log["entries"].items()
                if e["source"] == "backfill" and e.get("modelVersion") != version]:
        del log["entries"][mid]
    played = [m for m in results if m.season == season]
    missing = [m for m in played if match_id(season, m.home, m.away) not in log["entries"]]
    i, n = 0, 0
    while i < len(missing):
        as_of = missing[i].date.replace(hour=0, minute=0)
        batch = [m for m in missing[i:] if m.date < as_of + timedelta(days=7)]
        dc = DixonColes(xi=xi, xg_weight=xg_weight, draw_boost=draw_boost).fit(results, as_of)
        for m in batch:
            e = _entry(m, dc.predict(m.home, m.away), None, "backfill", rounds.get((m.home, m.away)))
            e["modelVersion"] = version
            log["entries"][match_id(season, m.home, m.away)] = e
            n += 1
        i += len(batch)
    return n


def settle(log: dict, results: list[Match], rounds: dict) -> int:
    """Cierra las entradas cuyo partido ya tiene resultado."""
    by_id = {match_id(m.season, m.home, m.away): m for m in results}
    n = 0
    for mid, e in log["entries"].items():
        m = by_id.get(mid)
        if e.get("round") is None:
            e["round"] = rounds.get((e["home"], e["away"]))
        if not m or e.get("result"):
            continue
        e["result"] = {"homeGoals": m.hg, "awayGoals": m.ag}
        if not e.get("market"):
            e["market"] = implied_probs(m.odds)  # cuotas de cierre si no registramos antes
            e["marketSource"] = "closing"
        n += 1
    return n


# ---------------------------------------------------------------- resumen para la app

def _outcome(r: dict) -> str:
    hg, ag = r["homeGoals"], r["awayGoals"]
    return "home" if hg > ag else "draw" if hg == ag else "away"


def _pick(p: dict) -> str:
    return max(OUTCOMES, key=lambda k: p[k])


def _metrics(items: list[dict], key: str) -> dict | None:
    items = [e for e in items if e.get(key)]
    if not items:
        return None
    n = len(items)
    hits = sum(_pick(e[key]) == _outcome(e["result"]) for e in items)
    ll = -sum(math.log(max(e[key][_outcome(e["result"])], 1e-12)) for e in items) / n
    return {"matches": n, "hits": hits, "accuracy": round(hits / n, 4), "logLoss": round(ll, 4)}


def summary(log: dict, season: str) -> dict:
    done = [e for e in log["entries"].values() if e["season"] == season and e.get("result")]
    pending = [e for e in log["entries"].values() if e["season"] == season and not e.get("result")]
    done.sort(key=lambda e: e["kickoff"], reverse=True)

    def goals_hits(e):
        r, p = e["result"], e["prediction"]
        tot = r["homeGoals"] + r["awayGoals"]
        return ((tot > 2.5) == (p["over25"] > 0.5),
                ((r["homeGoals"] > 0 and r["awayGoals"] > 0) == (p["btts"] > 0.5)),
                (r["homeGoals"], r["awayGoals"]) == (p["topScore"]["home"], p["topScore"]["away"]))

    gh = [goals_hits(e) for e in done]
    n = len(done) or 1

    # ¿cuánto fiarse? acierto según la confianza del favorito
    bands = []
    for lo, hi, label in ((0, 0.45, "Menos de 45 %"), (0.45, 0.60, "45–60 %"), (0.60, 1.01, "60 % o más")):
        sel = [e for e in done if lo <= max(e["prediction"][k] for k in OUTCOMES) < hi]
        if sel:
            hits = sum(_pick(e["prediction"]) == _outcome(e["result"]) for e in sel)
            avg = sum(max(e["prediction"][k] for k in OUTCOMES) for e in sel) / len(sel)
            bands.append({"label": label, "from": lo, "to": min(hi, 1.0),
                          "matches": len(sel), "accuracy": round(hits / len(sel), 4),
                          "expected": round(avg, 4)})

    # calibración: para todas las selecciones de todos los mercados, ¿cuántas se cumplieron según su probabilidad?
    edges = (0.0, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.01)
    bins = [[0, 0] for _ in edges[:-1]]
    for e in done:
        r = e["result"]
        for key, pk in (e["prediction"].get("markets") or {}).items():
            hit = market_hit(key, r["homeGoals"], r["awayGoals"])
            if hit is None:
                continue
            b = next(i for i in range(len(edges) - 1) if edges[i] <= pk < edges[i + 1])
            bins[b][0] += 1
            bins[b][1] += hit
    calibration = [{"from": edges[i], "to": min(edges[i + 1], 1.0), "selections": n, "hitRate": round(h / n, 4)}
                   for i, (n, h) in enumerate(bins) if n]

    # por mercado: si siempre eligieras la opción más probable, ¿cuánto acertarías?
    groups = {"1x2": ("1", "X", "2"), "doubleChance": ("1X", "X2", "12"), "dnb": ("dnb1", "dnb2"),
              "ou15": ("o15", "u15"), "ou25": ("o25", "u25"), "ou35": ("o35", "u35"), "btts": ("bttsY", "bttsN")}
    market_stats = []
    for gname, keys in groups.items():
        n = hits = 0
        for e in done:
            mk = e["prediction"].get("markets")
            if not mk:
                continue
            best = max(keys, key=lambda k: mk[k])
            hit = market_hit(best, e["result"]["homeGoals"], e["result"]["awayGoals"])
            if hit is None:
                continue
            n += 1
            hits += hit
        if n:
            market_stats.append({"market": gname, "matches": n, "accuracy": round(hits / n, 4)})

    # apuesta sugerida (cuota ≈ 2): gana solo si se cumplen todas sus selecciones
    sug_n = sug_hits = 0
    sug_odds = []
    for e in done:
        sg = e["prediction"].get("suggested")
        if not sg:
            continue
        r = e["result"]
        sug_n += 1
        sug_hits += all(market_hit(k, r["homeGoals"], r["awayGoals"]) for k in sg["legs"])
        sug_odds.append(sg["odds"])
    suggested_stats = ({"matches": sug_n, "hits": sug_hits, "accuracy": round(sug_hits / sug_n, 4),
                        "avgOdds": round(sum(sug_odds) / sug_n, 2)} if sug_n else None)

    rounds = []
    by_round = defaultdict(list)
    for e in done:
        by_round[e.get("round") or 0].append(e)
    for r, items in sorted(by_round.items(), reverse=True):
        rounds.append({"round": r, "model": _metrics(items, "prediction"), "market": _metrics(items, "market")})

    with_market = [e for e in done if e.get("market")]
    matches = []
    for e in done:
        out = _outcome(e["result"])
        matches.append({
            "id": match_id(e["season"], e["home"], e["away"]),
            "round": e.get("round"), "kickoff": e["kickoff"], "home": e["home"], "away": e["away"],
            "source": e["source"], "prediction": e["prediction"], "market": e.get("market"),
            "result": e["result"], "outcome": out, "pick": _pick(e["prediction"]),
            "hit": _pick(e["prediction"]) == out,
        })

    return {
        "model": _metrics(done, "prediction"),
        "modelSameMatches": _metrics(with_market, "prediction"),
        "market": _metrics(with_market, "market"),
        "over25Accuracy": round(sum(g[0] for g in gh) / n, 4),
        "bttsAccuracy": round(sum(g[1] for g in gh) / n, 4),
        "exactScoreHits": sum(g[2] for g in gh),
        "liveMatches": sum(e["source"] == "live" for e in done),
        "pending": len(pending),
        "confidence": bands,
        "calibration": calibration,
        "marketStats": market_stats,
        "suggestedStats": suggested_stats,
        "rounds": rounds,
        "matches": matches,
    }
