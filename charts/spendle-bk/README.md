# spendle-bk

Helm chart for the Spendle backend (Kotlin/Ktor API, port 8080), copied from the Spendle
repository. In this template it is deployed by `charts/spendle-platform`, which sets its values
from the client configuration; you normally don't edit this chart.

To override a value, use `spendleBk.values` in `charts/spendle-platform/values.yaml`.
Document storage settings (`storage.*`) are described at https://spendle.mtdtechnology.net/docs/storage.
