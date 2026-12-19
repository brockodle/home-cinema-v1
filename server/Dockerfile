# Build server; SMB library + Flutter desktop are the supported surfaces.
#
# Default: full in-image npm install + build.
# Local / VPN (Mullvad): Docker bridge DNS often cannot reach npm or Alpine mirrors.
#   scripts/docker-build.sh builds on the host first and sets USE_HOST_BUILD=1.
ARG USE_HOST_BUILD=0
ARG FFMPEG_IMAGE=mwader/static-ffmpeg:7.1

FROM node:22-alpine AS build
ARG USE_HOST_BUILD
WORKDIR /app
COPY package.json package-lock.json* ./
COPY server/package.json server/
# When USE_HOST_BUILD=1, npm install + tsc run on the host (see scripts/docker-build.sh).
# Inside Docker, npm often hangs here if bridge DNS cannot reach registry.npmjs.org (VPN/Mullvad).
RUN if [ "$USE_HOST_BUILD" != "1" ]; then \
      wget -q --spider --timeout=15 https://registry.npmjs.org/ 2>/dev/null \
        || (echo "ERROR: Docker cannot reach registry.npmjs.org (npm install would hang)." >&2; \
            echo "Run: npm run docker:build   (builds server on host, then docker compose build)" >&2; \
            exit 1); \
      npm install --workspaces --include-workspace-root; \
    fi
COPY . .
RUN if [ "$USE_HOST_BUILD" != "1" ]; then npm run build; fi

# ffmpeg/ffprobe — NVENC image on NAS (FFMPEG_IMAGE), static fallback for dev builds.
ARG FFMPEG_IMAGE=mwader/static-ffmpeg:7.1
FROM ${FFMPEG_IMAGE} AS ffmpeg
# Normalize layout: jrottenberg uses /usr/local/bin; mwader/static-ffmpeg uses /ffmpeg.
RUN mkdir -p /out && \
    if [ -x /usr/local/bin/ffmpeg ]; then cp /usr/local/bin/ffmpeg /out/ffmpeg; \
    elif [ -x /ffmpeg ]; then cp /ffmpeg /out/ffmpeg; \
    else echo "ffmpeg binary not found in ${FFMPEG_IMAGE}" >&2; exit 1; fi && \
    if [ -x /usr/local/bin/ffprobe ]; then cp /usr/local/bin/ffprobe /out/ffprobe; \
    elif [ -x /ffprobe ]; then cp /ffprobe /out/ffprobe; \
    else echo "ffprobe binary not found in ${FFMPEG_IMAGE}" >&2; exit 1; fi && \
    mkdir -p /out/usr-local-lib /out/cuda && \
    if [ -d /usr/local/lib ]; then cp -a /usr/local/lib/. /out/usr-local-lib/; fi && \
    if [ -d /usr/local/cuda ]; then cp -a /usr/local/cuda/. /out/cuda/; fi

FROM docker:27-cli AS dockercli

FROM node:22-bookworm-slim
COPY --from=ffmpeg /out/ffmpeg /usr/local/bin/ffmpeg
COPY --from=ffmpeg /out/ffprobe /usr/local/bin/ffprobe
COPY --from=ffmpeg /out/usr-local-lib /usr/local/lib
COPY --from=ffmpeg /out/cuda /usr/local/cuda
# Bundled CUDA "compat" libcuda shadows the host driver injected by nvidia-container-toolkit.
RUN rm -rf /usr/local/cuda/compat
ENV LD_LIBRARY_PATH=/usr/lib/x86_64-linux-gnu:/usr/local/lib:/usr/local/cuda/lib64:/usr/local/cuda/targets/x86_64-linux/lib
# unar: SubDL zip; tesseract + pgsrip: PGS/bitmap → SRT OCR for direct-play overlay.
# libgl1/libglib: OpenCV (pgsrip → cv2) on bookworm-slim.
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates libgomp1 libexpat1 unar \
      python3 python3-pip python3-venv \
      tesseract-ocr tesseract-ocr-eng \
      mkvtoolnix \
      libgl1 libglib2.0-0 libsm6 libxext6 libxrender1 \
    && python3 -m pip install --no-cache-dir --break-system-packages \
         'pgsrip[rapidocr]' opencv-python-headless \
    && rm -rf /var/lib/apt/lists/* \
    && ldconfig || true
# Plex SQLite resume (`PLEX_LOCAL_DOCKER=1`) runs `docker exec` against the host socket.
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
WORKDIR /app
ENV NODE_ENV=production
ARG USE_HOST_BUILD
COPY --from=build /app/package.json ./
COPY --from=build /app/package-lock.json* ./
COPY --from=build /app/server/package.json ./server/
COPY --from=build /app/server/dist ./server/dist
COPY --from=build /app/cast-receiver ./cast-receiver
# Native addons (better-sqlite3, ssh2) must match glibc bookworm — never copy Alpine node_modules.
RUN if [ "$USE_HOST_BUILD" != "1" ]; then \
      apt-get update && apt-get install -y --no-install-recommends python3 make g++ \
      && npm ci --workspaces --include-workspace-root --omit=dev \
      && npm cache clean --force \
      && apt-get purge -y python3 make g++ && apt-get autoremove -y \
      && rm -rf /var/lib/apt/lists/*; \
    fi
COPY --from=build /app/node_modules ./node_modules_from_build
RUN if [ "$USE_HOST_BUILD" = "1" ]; then \
      rm -rf ./node_modules && mv ./node_modules_from_build ./node_modules; \
    else \
      rm -rf ./node_modules_from_build; \
    fi
EXPOSE 8787
CMD ["node", "server/dist/index.js"]
