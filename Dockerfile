# Multi-stage build for efficient container size
FROM node:26.15.1-alpine3.24@sha256:dd6f241b9c59c6b93629e3b597f4581a834bce342b9834a68cd6cb264abe113f AS builder

# Build arguments
ARG VERSION="unknown"
ARG COMMIT_SHA="unknown"
ARG BUILD_DATE="unknown"

# Set working directory
WORKDIR /app

# Copy package files
COPY package*.json ./

# Install dependencies with GitHub Packages auth. BuildKit supplies the token
# as a temporary secret, so it is never included in image layers or metadata.
# The build caller must provide a secret named `github_token`.
RUN --mount=type=secret,id=github_token \
    set -eu; \
    echo "@wyre-ai:registry=https://npm.pkg.github.com" > .npmrc; \
    echo "//npm.pkg.github.com/:_authToken=$(cat /run/secrets/github_token)" >> .npmrc; \
    npm ci --ignore-scripts; \
    rm -f .npmrc

# Copy source code
COPY . .

# Build the application
RUN npm run build

# Prune dev dependencies in the builder stage with the same temporary secret.
RUN --mount=type=secret,id=github_token \
    set -eu; \
    echo "@wyre-ai:registry=https://npm.pkg.github.com" > .npmrc; \
    echo "//npm.pkg.github.com/:_authToken=$(cat /run/secrets/github_token)" >> .npmrc; \
    npm prune --omit=dev; \
    rm -f .npmrc

# Production stage
FROM node:26.15.1-alpine3.24@sha256:dd6f241b9c59c6b93629e3b597f4581a834bce342b9834a68cd6cb264abe113f AS production

# Keep the reviewed Node base digest and require patched Alpine runtime packages.
# The BusyBox build ships these three packages in the base image.
RUN apk add --no-cache --upgrade \
    'busybox>=1.37.0-r35' \
    'busybox-binsh>=1.37.0-r35' \
    'ssl_client>=1.37.0-r35' \
    'libcrypto3>=3.5.10-r0' \
    'libssl3>=3.5.10-r0'

# Preserve the existing zlib mitigation and its release-contract check.
RUN apk add --no-cache 'zlib>=1.4-r0'

# Create a non-root user for security
RUN addgroup -g 1001 -S datto && \
    adduser -S datto -u 1001 -G datto

# Set working directory
WORKDIR /app

# Copy package files and built application from builder stage
COPY package*.json ./
COPY --from=builder /app/dist ./dist
COPY --from=builder /app/node_modules ./node_modules

# The runtime starts directly with Node. Remove build-only npm and its separate
# dependency tree instead of shipping vulnerable CLI packages in production.
RUN npm cache clean --force && \
    rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

# Create logs directory
RUN mkdir -p /app/logs && chown -R datto:datto /app

# Switch to non-root user
USER datto

# Expose port for HTTP transport
EXPOSE 8080

# Health check against the actual HTTP endpoint
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
  CMD wget --no-verbose --tries=1 --spider http://localhost:8080/health || exit 1

# Set environment variables
ENV NODE_ENV=production
ENV MCP_TRANSPORT=http
ENV MCP_HTTP_PORT=8080
ENV MCP_HTTP_HOST=0.0.0.0
# Default to env mode for backward compatibility; set to 'gateway' for hosted deployment
ENV AUTH_MODE=env

# Start the application
CMD ["node", "dist/index.js"]

# Build arguments for runtime
ARG VERSION="unknown"
ARG COMMIT_SHA="unknown"
ARG BUILD_DATE="unknown"

# OCI labels for metadata
LABEL maintainer="engineering@wyre.ai"
LABEL version="${VERSION}"
LABEL description="Datto RMM MCP Server - Model Context Protocol server for Datto RMM"
LABEL org.opencontainers.image.title="datto-rmm-mcp"
LABEL org.opencontainers.image.description="Model Context Protocol server for Datto RMM integration"
LABEL org.opencontainers.image.version="${VERSION}"
LABEL org.opencontainers.image.created="${BUILD_DATE}"
LABEL org.opencontainers.image.revision="${COMMIT_SHA}"
LABEL org.opencontainers.image.source="https://github.com/DDePuy2015/datto-rmm-mcp"
LABEL org.opencontainers.image.documentation="https://github.com/WYRE-AI/datto-rmm-mcp/blob/main/README.md"
LABEL org.opencontainers.image.url="https://github.com/WYRE-AI/datto-rmm-mcp/pkgs/container/datto-rmm-mcp"
LABEL org.opencontainers.image.vendor="WYRE-AI"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL io.modelcontextprotocol.server.name="io.github.WYRE-AI/datto-rmm-mcp"
