FROM mcr.microsoft.com/azure-databases/data-api-builder:2.0.0-rc
# Multi-server routing PoC — copies 4 config files into the DAB working dir.
# DAB loads dab-config.json on startup and follows data-source-files[] to
# load the other 3. Each child file has its OWN connection string targeting
# a different SQL server/database via a different env var.
COPY dab-config.json         /App/dab-config.json
COPY dab-config.orders.json  /App/dab-config.orders.json
COPY dab-config.gl.json      /App/dab-config.gl.json
COPY dab-config.ap.json      /App/dab-config.ap.json
