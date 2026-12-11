FROM node:22-bookworm-slim AS engine
ARG GODOT_VERSION=4.7.2
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl unzip libfontconfig1 libgl1 libx11-6 libxcursor1 \
    libxi6 libxinerama1 libxrandr2 libwayland-client0 libasound2 \
    && rm -rf /var/lib/apt/lists/* \
    && apt_arch="$(dpkg --print-architecture)" \
    && case "$apt_arch" in amd64) arch=x86_64 ;; arm64) arch=arm64 ;; *) exit 1 ;; esac \
    && tag="${GODOT_VERSION}-stable" \
    && curl -fsSL "https://github.com/godotengine/godot-builds/releases/download/${tag}/Godot_v${tag}_linux.${arch}.zip" -o /tmp/godot.zip \
    && unzip -p /tmp/godot.zip "Godot_v${tag}_linux.${arch}" > /usr/local/bin/godot \
    && chmod +x /usr/local/bin/godot && rm /tmp/godot.zip

FROM engine AS exporter
ARG GODOT_VERSION=4.7.2
WORKDIR /app
COPY . .
RUN tag="${GODOT_VERSION}-stable" \
    && dir="/root/.local/share/godot/export_templates/${GODOT_VERSION}.stable" \
    && mkdir -p "$dir" /app/build \
    && curl -fsSL "https://github.com/godotengine/godot-builds/releases/download/${tag}/Godot_v${tag}_export_templates.tpz" -o /tmp/templates.tpz \
    && unzip -p /tmp/templates.tpz templates/web_nothreads_release.zip > "$dir/web_nothreads_release.zip" \
    && unzip -p /tmp/templates.tpz templates/web_nothreads_debug.zip > "$dir/web_nothreads_debug.zip" \
    && rm /tmp/templates.tpz \
    && godot --headless --path /app --editor --import --quit \
    && godot --headless --path /app --export-release Web build/index.html \
    && gzip -kf build/index.wasm build/index.pck

FROM engine AS runner
WORKDIR /app
COPY project.godot rules.gd room_server.gd ./
COPY scripts/serve.mjs scripts/serve.mjs
COPY --from=exporter /app/build /app/build
ENV PORT=8080
EXPOSE 8080
USER node
CMD ["node", "scripts/serve.mjs"]
