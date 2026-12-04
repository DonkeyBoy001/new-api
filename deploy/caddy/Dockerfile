# 带 DNS 验证插件的 Caddy：多节点部署时用 DNS-01 申请证书。
# 多个节点共用同一个域名、按地区解析时，Let's Encrypt 的 HTTP 验证请求可能落到另一个节点上，
# 所以必须改用 DNS 验证。这里集成腾讯云 DNSPod（支持按「境内 / 境外」分线路解析）。
FROM caddy:2.11-builder AS builder
# 大陆服务器构建时传入 GOPROXY=https://goproxy.cn,direct
ARG GOPROXY=https://proxy.golang.org,direct
ENV GOPROXY=${GOPROXY}
RUN xcaddy build --with github.com/caddy-dns/tencentcloud

FROM caddy:2.11
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
