FROM node:24-bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       ca-certificates curl ffmpeg python3 python3-venv \
    && python3 -m venv /opt/yt-dlp-venv \
    && /opt/yt-dlp-venv/bin/pip install --no-cache-dir "yt-dlp[default,curl-cffi]" \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY package*.json ./
RUN npm ci --omit=dev

COPY . .

RUN mkdir -p /tmp/naive-downloads \
    && chown -R node:node /app /tmp/naive-downloads

ENV NODE_ENV=production
ENV HOST=0.0.0.0
ENV YTDLP=/opt/yt-dlp-venv/bin/yt-dlp
ENV FFMPEG=/usr/bin/ffmpeg
ENV DOWNLOAD_DIR=/tmp/naive-downloads
ENV HISTORY_FILE=/tmp/naive-history.json
ENV CONCURRENCY=1

EXPOSE 3000

USER node

CMD ["npm", "start"]
