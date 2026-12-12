FROM debian:12.13-slim
RUN apt-get update && apt-get install -y --no-install-recommends stress-ng=0.15.06-2 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /tmp
USER 65532:65532
ENTRYPOINT ["stress-ng"]
