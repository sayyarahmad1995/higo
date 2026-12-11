# CI fixture only. No private application source or credentials.
FROM golang:1.26-alpine@sha256:7092ef53ed1c692a612acc4547cd4f7779deff8936f5e12bd0da12e61fc06b95 AS build
WORKDIR /src
COPY server.go .
RUN CGO_ENABLED=0 GO111MODULE=off go build -o /server server.go
FROM postgres:17-alpine
COPY --from=build /server /usr/local/bin/higo-api
COPY version /fixture/version
COPY plan /fixture/plan
COPY migrate.sh /usr/local/bin/higo-migrate
RUN chmod 755 /usr/local/bin/higo-migrate
ENTRYPOINT ["/usr/local/bin/higo-api"]
