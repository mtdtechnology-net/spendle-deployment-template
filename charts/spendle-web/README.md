# spendle-web

Helm chart for the Spendle web workspace (Next.js, port 3000), copied from the Spendle
repository. In this template it is deployed by `charts/spendle-platform`, which sets its values
from the client configuration; you normally don't edit this chart.

To override a value, use `spendleWeb.values` in `charts/spendle-platform/values.yaml`.
