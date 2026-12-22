# ET Score — Premier Predictor


App personal de pronósticos de la Premier League, **ET by Edwin Tunjano**.
App personal de análisis y predicción de la Premier League.

```
model/   Python: descarga datos, entrena Elo + Dixon-Coles, genera output/predictions.json
ios/     App SwiftUI (iOS 17+) que consume predictions.json
```

## Modelo

```bash
cd model
python3 -m venv .venv && .venv/bin/pip install numpy scipy requests   # solo la primera vez
.venv/bin/python build.py                        # genera output/predictions.json y actualiza el historial
.venv/bin/python backtest.py --seasons 2627 --xg 0.5  # backtest vs. el mercado
```

- **Modelo**: Dixon-Coles entrenado con 50 % goles reales + 50 % xG (`XG_WEIGHT` en `build.py`).
  En el backtest 2026/27: log loss 1.017 con xG vs 1.039 sin xG (mercado: 1.031).
- **Historial** (`history/predictions_log.json`): cada vez que corres `build.py` se guarda la predicción de
  los partidos de los próximos 8 días y se cierran los que ya tienen resultado. Una predicción no se toca
  después del partido. Las jornadas previas a crear el historial están reconstruidas (`source: backfill`).
  **Versiona este archivo**: es tu registro real de aciertos. Corre `build.py` al menos una vez antes de cada jornada.

Fuentes:
- **football-data.co.uk**: resultados históricos, xG (desde 2026/27) y cuotas de ~7 casas (1X2 y más/menos 2,5)
  de la jornada en curso. Se cachean en `model/data/`.
- **The Odds API** (opcional, gratis 500 créditos/mes): cuotas 1X2 y de goles de muchas casas para las próximas
  1–2 semanas. Crea una clave en https://the-odds-api.com y guárdala en `model/.odds_api_key`
  (o en la variable `ODDS_API_KEY`). Cada consulta gasta ~4 créditos y se cachea 6 h.
- **Escudos**: CDN de la Premier League (vía la API de Fantasy PL); la app los guarda en caché.
- **API pública de Fantasy Premier League**: calendario completo con horas en UTC.

## Publicación automática

`.github/workflows/update.yml` corre **cada hora** en GitHub Actions: ejecuta `build.py`, guarda el historial
y la caché de cuotas en el repo, y publica el resultado en GitHub Pages:

https://aramis11.github.io/premier-predictor/predictions.json

- Las cuotas de The Odds API se piden como mucho cada 6 h (`ODDS_API_CACHE_H`) para no pasar de 500 créditos/mes.
- La clave está en el secreto del repositorio `ODDS_API_KEY` (Settings → Secrets → Actions).
- Para lanzarlo a mano: pestaña **Actions → Actualizar predicciones → Run workflow**.

## App iOS

1. Abre `ios/PremierPredictor.xcodeproj` en Xcode 26 y ejecuta en el simulador.
2. La app descarga los datos de GitHub Pages al abrirse (y al volver a ella, como mucho cada 30 min).
   Trae además un `predictions.json` incluido por si no hay conexión. Para desarrollo local:
   ```bash
   cd model && .venv/bin/python build.py && cd output && python3 -m http.server 8000
   ```
   y en la app desliza hacia abajo para actualizar (o pestaña Modelo → Actualizar ahora).
   En un iPhone físico, cambia la URL por la IP de tu Mac (`http://192.168.x.x:8000/predictions.json`).

Para actualizar el JSON incluido en la app: `cp model/output/predictions.json ios/PremierPredictor/`.
