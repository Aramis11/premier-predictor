"""Modelos: Elo y Dixon-Coles (Poisson bivariado con corrección de marcadores bajos)."""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import datetime

import numpy as np
from scipy.optimize import minimize
from scipy.stats import poisson

from data import Match

# ---------------------------------------------------------------- Elo


@dataclass
class Elo:
    k: float = 20.0
    home_adv: float = 60.0
    new_team: float = 1420.0       # equipos ascendidos arrancan por debajo de la media
    season_regress: float = 0.80   # al cambiar de temporada se acerca un 20 % a 1500
    ratings: dict[str, float] = field(default_factory=dict)
    history: dict[str, list[tuple[str, float]]] = field(default_factory=dict)  # (temporada, rating) tras cada partido
    _season: str = ""

    def expected(self, home: str, away: str) -> float:
        rh, ra = self.get(home), self.get(away)
        return 1 / (1 + 10 ** (-(rh + self.home_adv - ra) / 400))

    def get(self, team: str) -> float:
        return self.ratings.get(team, self.new_team)

    def update(self, m: Match) -> None:
        if m.season and m.season != self._season:
            if self._season:
                self.ratings = {t: 1500 + (r - 1500) * self.season_regress for t, r in self.ratings.items()}
            self._season = m.season
        exp = self.expected(m.home, m.away)
        res = 1.0 if m.hg > m.ag else 0.5 if m.hg == m.ag else 0.0
        margin = abs(m.hg - m.ag)
        mult = 1.0 if margin <= 1 else (1.5 if margin == 2 else (11 + margin) / 8)
        delta = self.k * mult * (res - exp)
        self.ratings[m.home] = self.get(m.home) + delta
        self.ratings[m.away] = self.get(m.away) - delta
        for t in (m.home, m.away):
            self.history.setdefault(t, []).append((m.season, self.ratings[t]))

    def season_history(self, team: str, season: str) -> list[int]:
        return [round(r) for s, r in self.history.get(team, []) if s == season]

    def fit(self, matches: list[Match]) -> "Elo":
        for m in matches:
            self.update(m)
        return self


# ---------------------------------------------------------------- Dixon-Coles

MAX_GOALS = 10


def _tau(x, y, lam, mu, rho):
    """Corrección Dixon-Coles para 0-0, 1-0, 0-1, 1-1 (vectorizada)."""
    t = np.ones_like(lam)
    t = np.where((x == 0) & (y == 0), 1 - lam * mu * rho, t)
    t = np.where((x == 0) & (y == 1), 1 + lam * rho, t)
    t = np.where((x == 1) & (y == 0), 1 + mu * rho, t)
    t = np.where((x == 1) & (y == 1), 1 - rho, t)
    return t


@dataclass
class DixonColes:
    xi: float = 0.0019            # decaimiento temporal por día (vida media ≈ 1 año)
    xg_weight: float = 0.0        # 0 = goles reales; >0 mezcla con xG cuando existe
    draw_boost: float = 0.0       # infla la diagonal (empates); corrige la subestimación típica de Poisson
    teams: list[str] = field(default_factory=list)
    attack: dict[str, float] = field(default_factory=dict)
    defence: dict[str, float] = field(default_factory=dict)
    home: float = 0.25
    rho: float = -0.05

    def fit(self, matches: list[Match], as_of: datetime) -> "DixonColes":
        ms = [m for m in matches if m.played and m.date < as_of]
        self.n_matches = len(ms)
        self.n_xg = sum(m.hxg is not None for m in ms)
        self.teams = sorted({m.home for m in ms} | {m.away for m in ms})
        idx = {t: i for i, t in enumerate(self.teams)}
        n = len(self.teams)
        hi = np.array([idx[m.home] for m in ms])
        ai = np.array([idx[m.away] for m in ms])
        hg = np.array([m.hg for m in ms], dtype=float)
        ag = np.array([m.ag for m in ms], dtype=float)
        if self.xg_weight > 0:
            w_ = self.xg_weight
            hgf = np.array([(1 - w_) * m.hg + w_ * m.hxg if m.hxg is not None else m.hg for m in ms])
            agf = np.array([(1 - w_) * m.ag + w_ * m.axg if m.axg is not None else m.ag for m in ms])
        else:
            hgf, agf = hg, ag
        days = np.array([(as_of - m.date).days for m in ms], dtype=float)
        w = np.exp(-self.xi * days)
        lgam_h = np.array([math.lgamma(g + 1) for g in hgf])
        lgam_a = np.array([math.lgamma(g + 1) for g in agf])

        def unpack(p):
            att = np.append(p[: n - 1], -p[: n - 1].sum())  # suma de ataques = 0
            dfn = p[n - 1 : 2 * n - 1]
            return att, dfn, p[-2], p[-1]

        def nll(p):
            att, dfn, home, rho = unpack(p)
            lam = np.exp(att[hi] + dfn[ai] + home)
            mu = np.exp(att[ai] + dfn[hi])
            ll = (hgf * np.log(lam) - lam - lgam_h) + (agf * np.log(mu) - mu - lgam_a)
            tau = _tau(hg, ag, lam, mu, rho)
            ll = ll + np.log(np.clip(tau, 1e-10, None))
            return -(w * ll).sum()

        x0 = np.concatenate([np.zeros(n - 1), np.zeros(n), [0.25, -0.05]])
        bounds = [(-3, 3)] * (2 * n - 1) + [(-1, 1), (-0.3, 0.3)]
        res = minimize(nll, x0, method="L-BFGS-B", bounds=bounds)
        att, dfn, self.home, self.rho = unpack(res.x)
        self.attack = dict(zip(self.teams, att))
        self.defence = dict(zip(self.teams, dfn))
        return self

    def _strength(self, team: str) -> tuple[float, float]:
        if team in self.attack:
            return self.attack[team], self.defence[team]
        # equipo sin historial (recién ascendido): percentil bajo
        a = float(np.percentile(list(self.attack.values()), 20))
        d = float(np.percentile(list(self.defence.values()), 80))
        return a, d

    def expected_goals(self, home: str, away: str) -> tuple[float, float]:
        ah, dh = self._strength(home)
        aa, da = self._strength(away)
        return math.exp(ah + da + self.home), math.exp(aa + dh)

    def team_profile(self, team: str) -> dict:
        """Fuerza del equipo traducida a goles contra un rival promedio en campo neutral."""
        att, dfn = self._strength(team)
        avg_def = float(np.mean(list(self.defence.values())))
        half_home = self.home / 2
        gf = math.exp(att + avg_def + half_home)
        ga = math.exp(dfn + half_home)  # ataque promedio = 0
        mat = self._matrix(gf, ga)
        return {"goalsFor": round(gf, 2), "goalsAgainst": round(ga, 2),
                "winVsAverage": round(float(np.tril(mat, -1).sum()), 3),
                "drawVsAverage": round(float(np.trace(mat)), 3)}

    def score_matrix(self, home: str, away: str, home_mult: float = 1.0, away_mult: float = 1.0) -> np.ndarray:
        lam, mu = self.expected_goals(home, away)
        return self._matrix(lam * home_mult, mu * away_mult)

    def _matrix(self, lam: float, mu: float) -> np.ndarray:
        g = np.arange(MAX_GOALS + 1)
        mat = np.outer(poisson.pmf(g, lam), poisson.pmf(g, mu))
        x, y = np.meshgrid(g, g, indexing="ij")
        mat *= _tau(x, y, np.full_like(mat, lam), np.full_like(mat, mu), self.rho)
        if self.draw_boost:
            np.fill_diagonal(mat, np.diag(mat) * (1 + self.draw_boost))
        return mat / mat.sum()

    def predict(self, home: str, away: str, home_mult: float = 1.0, away_mult: float = 1.0) -> dict:
        """home_mult/away_mult: multiplicadores del ataque (p. ej. por bajas)."""
        mat = self.score_matrix(home, away, home_mult, away_mult)
        lam, mu = self.expected_goals(home, away)
        lam, mu = lam * home_mult, mu * away_mult
        flat = [(mat[i, j], i, j) for i in range(7) for j in range(7)]
        flat.sort(reverse=True)
        mk = markets_from_matrix(mat)
        suggested = suggest_bet(mat)
        return {
            "home": mk["1"], "draw": mk["X"], "away": mk["2"],
            "xgHome": lam, "xgAway": mu,
            "over25": mk["o25"], "btts": mk["bttsY"],
            "topScores": [{"home": i, "away": j, "p": float(p)} for p, i, j in flat[:6]],
            "markets": {k: round(v, 4) for k, v in mk.items()},
            "suggested": suggested,
        }


# Mercados de apuesta derivados de la matriz de marcadores.
# Claves estables: la app y el historial dependen de ellas.
def markets_from_matrix(mat: np.ndarray) -> dict[str, float]:
    g = np.arange(mat.shape[0])
    tot = g[:, None] + g[None, :]
    h, d, a = float(np.tril(mat, -1).sum()), float(np.trace(mat)), float(np.triu(mat, 1).sum())
    m = {"1": h, "X": d, "2": a, "1X": h + d, "X2": d + a, "12": h + a,
         "dnb1": h / (h + a), "dnb2": a / (h + a)}  # empate no apuesta (se devuelve si empatan)
    for line in (1.5, 2.5, 3.5):
        o = float(mat[tot > line].sum())
        key = str(line).replace(".", "")
        m[f"o{key}"], m[f"u{key}"] = o, 1 - o
    m["bttsY"] = float(mat[1:, 1:].sum())
    m["bttsN"] = 1 - m["bttsY"]
    m["homeScores"] = float(mat[1:, :].sum())
    m["awayScores"] = float(mat[:, 1:].sum())
    return m


# Grupos de mercados para combinar (máximo una selección por grupo)
COMBO_GROUPS = {
    "result": ("1", "X", "2", "1X", "X2", "12"),
    "total": ("o15", "u15", "o25", "u25", "o35", "u35"),
    "btts": ("bttsY", "bttsN"),
}


def _mask(key: str, n: int) -> np.ndarray:
    """Marcadores (i, j) en los que se cumple la selección."""
    i, j = np.meshgrid(np.arange(n), np.arange(n), indexing="ij")
    tot = i + j
    return {
        "1": i > j, "X": i == j, "2": i < j, "1X": i >= j, "X2": i <= j, "12": i != j,
        "o15": tot > 1.5, "u15": tot < 1.5, "o25": tot > 2.5, "u25": tot < 2.5,
        "o35": tot > 3.5, "u35": tot < 3.5,
        "bttsY": (i > 0) & (j > 0), "bttsN": ~((i > 0) & (j > 0)),
    }[key]


def suggest_bet(mat: np.ndarray, target_odds: float = 2.0, min_leg: float = 0.5) -> dict | None:
    """La combinación (1 a 3 selecciones del mismo partido) más probable cuya cuota justa sea ≥ target_odds.
    La probabilidad conjunta sale de la matriz de marcadores, así que la correlación entre selecciones
    (p. ej. 'más de 2,5' y 'ambos marcan') está bien contada."""
    from itertools import combinations, product
    n = mat.shape[0]
    masks = {k: _mask(k, n) for keys in COMBO_GROUPS.values() for k in keys}
    prob = {k: float(mat[m].sum()) for k, m in masks.items()}
    best = None
    groups = list(COMBO_GROUPS.values())
    for r in (1, 2, 3):
        for gs in combinations(groups, r):
            for legs in product(*gs):
                if any(prob[k] < min_leg for k in legs) and r > 1:
                    continue  # en combinadas, cada pierna debe ser probable por sí sola
                m = np.logical_and.reduce([masks[k] for k in legs])
                p = float(mat[m].sum())
                if p <= 0 or 1 / p < target_odds:
                    continue
                # descarta piernas que no aportan nada (ya implicadas por las otras)
                if r > 1 and any(abs(float(mat[np.logical_and.reduce([masks[x] for x in legs if x != k])].sum()) - p) < 1e-9
                                 for k in legs):
                    continue
                cand = (p, -r)
                if best is None or cand > best[0]:
                    best = (cand, legs, p)
    if not best:
        return None
    _, legs, p = best
    return {"legs": list(legs), "p": round(p, 4), "odds": round(1 / p, 2),
            "legP": {k: round(prob[k], 4) for k in legs}}


def market_hit(key: str, hg: int, ag: int) -> bool | None:
    """¿Se cumplió la selección? None = apuesta devuelta (empate no apuesta con empate)."""
    tot = hg + ag
    if key in ("dnb1", "dnb2") and hg == ag:
        return None
    return {
        "1": hg > ag, "X": hg == ag, "2": hg < ag,
        "1X": hg >= ag, "X2": hg <= ag, "12": hg != ag,
        "dnb1": hg > ag, "dnb2": hg < ag,
        "o15": tot > 1.5, "u15": tot < 1.5, "o25": tot > 2.5, "u25": tot < 2.5,
        "o35": tot > 3.5, "u35": tot < 3.5,
        "bttsY": hg > 0 and ag > 0, "bttsN": not (hg > 0 and ag > 0),
        "homeScores": hg > 0, "awayScores": ag > 0,
    }[key]


def implied_probs(odds: tuple[float, float, float] | None) -> dict | None:
    """Probabilidades implícitas de las cuotas, quitando el margen de la casa."""
    if not odds:
        return None
    inv = [1 / o for o in odds]
    s = sum(inv)
    return {"home": inv[0] / s, "draw": inv[1] / s, "away": inv[2] / s}
