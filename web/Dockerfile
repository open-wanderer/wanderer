# Browser WASM is independent of the architecture of the final Node image.
FROM --platform=$BUILDPLATFORM rust:1.92.0-slim-bookworm@sha256:f1f73538ebe623fd3673a35aff3df358ae1084c64c55646516e5b17b321b6c9b AS print-profile-wasm

WORKDIR /app/scripts/print-profile-krilla

COPY scripts/print-profile-krilla/Cargo.toml scripts/print-profile-krilla/Cargo.lock scripts/print-profile-krilla/compile-wasm.sh ./
COPY scripts/print-profile-krilla/src ./src
RUN bash compile-wasm.sh

FROM node:22-alpine AS build-env

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci

COPY . .
COPY --from=print-profile-wasm /app/src/lib/util/print-profile/generated/print_profile_krilla.wasm ./src/lib/util/print-profile/generated/print_profile_krilla.wasm
RUN npm run build

FROM node:22-alpine

RUN apk add --no-cache curl

WORKDIR /app
RUN mkdir -p uploads

COPY --from=build-env /app/build ./build
COPY --from=build-env /app/package.json /app/package-lock.json ./
RUN npm ci --omit=dev

COPY watcher.js server.js ./
COPY src/lib/server/upload_body_limit.js ./src/lib/server/

ENV \
    MEILI_URL=http://127.0.0.1:7700 \
    PUBLIC_DISABLE_SIGNUP=false \
    PUBLIC_OVERPASS_API_URL= \
    PUBLIC_POCKETBASE_URL=http://127.0.0.1:8090 \
    UPLOAD_PASSWORD= \
    UPLOAD_USER=

EXPOSE 3000

CMD ["npm", "run", "start"]
