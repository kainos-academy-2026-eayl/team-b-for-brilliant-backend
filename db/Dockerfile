FROM golang:1.27.5 AS gosu-build

RUN CGO_ENABLED=0 GOTOOLCHAIN=local GOBIN=/out \
    go install -trimpath github.com/tianon/gosu@29b939aa5bd4dc588af765b8248f6e39150d2565 \
    && go version -m /out/gosu

FROM postgres:17-alpine

COPY --from=gosu-build /out/gosu /usr/local/bin/gosu

# Runs once, on first start with an empty data directory
COPY init/ /docker-entrypoint-initdb.d/
