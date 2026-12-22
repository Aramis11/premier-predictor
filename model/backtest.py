"""Backtest walk-forward: reentrena cada semana y predice solo partidos futuros."""
from __future__ import annotations

import argparse
import math
from datetime import timedelta

from data import current_season_code, load_results, season_codes
from models import DixonColes, implied_probs


def outcome(m) -> str:
    return "home" if m.hg > m.ag else "draw" if m.hg == m.ag else "away"


def score(preds: list[tuple[dict, str]]) -> dict:
    n = len(preds)
    ll = -sum(math.log(max(p[o], 1e-12)) for p, o in preds) / n
    brier = sum(sum((p[k] - (k == o)) ** 2 for k in ("home", "draw", "away")) for p, o in preds) / n
    acc = sum(max(p, key=lambda k: p[k] if k in ("home", "draw", "away") else -1) == o for p, o in preds) / n
    return {"matches": n, "logLoss": round(ll, 4), "brier": round(brier, 4), "accuracy": round(acc, 4)}


def run(test_seasons: list[str], xi: float = 0.0019, xg_weight: float = 0.0, verbose=True) -> dict:
    cur = current_season_code()
    seasons = season_codes(6, cur)
    all_m = load_results(seasons, cur)
    test = [m for m in all_m if m.season in test_seasons]
    model_preds, market_preds = [], []
    i = 0
    while i < len(test):
        as_of = test[i].date.replace(hour=0, minute=0)
        week_end = as_of + timedelta(days=7)
        batch = [m for m in test[i:] if m.date < week_end]
        dc = DixonColes(xi=xi, xg_weight=xg_weight).fit(all_m, as_of)
        for m in batch:
            p = dc.predict(m.home, m.away)
            mk = implied_probs(m.odds)
            if mk:  # solo partidos con cuotas, para comparar en igualdad
                model_preds.append((p, outcome(m)))
                market_preds.append((mk, outcome(m)))
        i += len(batch)
    res = {"seasons": test_seasons, "model": score(model_preds), "market": score(market_preds),
           "xi": xi, "xgWeight": xg_weight}
    if verbose:
        print(f"Temporadas {test_seasons}  xi={xi} xg_weight={xg_weight}")
        print(f"  Modelo : {res['model']}")
        print(f"  Mercado: {res['market']}")
    return res


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--seasons", nargs="+", default=["2526"])
    ap.add_argument("--xi", type=float, default=0.0019)
    ap.add_argument("--xg", type=float, default=0.0)
    a = ap.parse_args()
    run(a.seasons, a.xi, a.xg)
