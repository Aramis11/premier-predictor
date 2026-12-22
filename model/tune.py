"""Ajuste de parámetros con backtest walk-forward en varias temporadas.

Para cada valor de ξ (decaimiento temporal) reentrena el modelo cada semana con datos anteriores y guarda
la matriz de marcadores de cada partido. Sobre esas matrices prueba un factor de empates (inflar la
diagonal) sin tener que reentrenar. Métrica principal: log loss 1X2 (menor = mejor).

Uso: python tune.py
"""
from __future__ import annotations

import math
from datetime import timedelta

import numpy as np

from data import current_season_code, load_results, season_codes
from models import DixonColes, implied_probs

TEST_SEASONS = ["2324", "2425", "2526", "2627"]
XIS = [0.0012, 0.0019, 0.0026, 0.0035]
DRAW_BOOSTS = [0.0, 0.05, 0.10, 0.15, 0.20, 0.25]


def outcome(m) -> int:
    return 0 if m.hg > m.ag else 1 if m.hg == m.ag else 2


def walk_forward(all_m, xi: float, xg_weight: float = 0.5):
    """[(partido, matriz)] para todos los partidos de TEST_SEASONS."""
    test = [m for m in all_m if m.season in TEST_SEASONS]
    out, i = [], 0
    while i < len(test):
        as_of = test[i].date.replace(hour=0, minute=0)
        batch = [m for m in test[i:] if m.date < as_of + timedelta(days=7)]
        dc = DixonColes(xi=xi, xg_weight=xg_weight).fit(all_m, as_of)
        out += [(m, dc.score_matrix(m.home, m.away)) for m in batch]
        i += len(batch)
    return out


def probs(mat: np.ndarray, boost: float) -> np.ndarray:
    m = mat.copy()
    np.fill_diagonal(m, np.diag(m) * (1 + boost))
    m /= m.sum()
    return np.array([np.tril(m, -1).sum(), np.trace(m), np.triu(m, 1).sum()])


def evaluate(rows, boost: float, season: str | None = None) -> dict:
    sel = [(m, mat) for m, mat in rows if season is None or m.season == season]
    ll = draw_pred = 0.0
    hits = draws = 0
    for m, mat in sel:
        p = probs(mat, boost)
        o = outcome(m)
        ll -= math.log(max(p[o], 1e-12))
        hits += int(np.argmax(p) == o)
        draw_pred += p[1]
        draws += o == 1
    n = len(sel)
    return {"n": n, "logLoss": ll / n, "acc": hits / n, "drawPred": draw_pred / n, "drawReal": draws / n}


def market(rows, season: str | None = None) -> float:
    sel = [m for m, _ in rows if (season is None or m.season == season) and m.odds]
    ll = 0.0
    for m in sel:
        mk = implied_probs(m.odds)
        ll -= math.log([mk["home"], mk["draw"], mk["away"]][outcome(m)])
    return ll / len(sel)


def main():
    cur = current_season_code()
    all_m = load_results(season_codes(8, cur), cur)

    results = {}
    for xi in XIS:
        rows = walk_forward(all_m, xi)
        results[xi] = rows
        print(f"ξ={xi}: {len(rows)} partidos evaluados")

    base = results[0.0019]
    print("\n1) ¿Subestima los empates en todas las temporadas? (modelo actual, ξ=0.0019, sin ajuste)")
    for s in TEST_SEASONS:
        r = evaluate(base, 0.0, s)
        print(f"   {s}: empates predichos {r['drawPred']:.1%} vs reales {r['drawReal']:.1%}  "
              f"| log loss {r['logLoss']:.4f} (mercado {market(base, s):.4f})")

    print("\n2) Rejilla ξ × factor de empates (log loss total, 4 temporadas)")
    print("   ξ \\ empates " + "".join(f"{b:>8.0%}" for b in DRAW_BOOSTS))
    best = None
    for xi, rows in results.items():
        line = []
        for b in DRAW_BOOSTS:
            ll = evaluate(rows, b)["logLoss"]
            line.append(ll)
            if best is None or ll < best[0]:
                best = (ll, xi, b)
        print(f"   {xi:<12}" + "".join(f"{v:8.4f}" for v in line))

    ll, xi, b = best
    cur_ll = evaluate(base, 0.0)["logLoss"]
    print(f"\n   Actual  (ξ=0.0019, empates +0%): {cur_ll:.4f}")
    print(f"   Mejor   (ξ={xi}, empates +{b:.0%}): {ll:.4f}  → mejora {cur_ll - ll:+.4f}")
    print("\n3) Mejor combinación por temporada (para ver si es estable):")
    for s in TEST_SEASONS:
        a = evaluate(base, 0.0, s)
        n = evaluate(results[xi], b, s)
        print(f"   {s}: actual {a['logLoss']:.4f} → nuevo {n['logLoss']:.4f} ({a['logLoss'] - n['logLoss']:+.4f})"
              f" | empates predichos {n['drawPred']:.1%} vs reales {n['drawReal']:.1%}")


if __name__ == "__main__":
    main()
