// k6 压测脚本：模拟大量用户同时调用 /v1/chat/completions。
//
// 用法（不需要安装 k6，用 Docker 运行）：
//   docker run --rm -i --network host -e BASE_URL=https://api.example.com -e API_KEY=sk-xxx \
//     -e VUS=200 -e DURATION=2m -e STREAM=true grafana/k6:1.3.0 run - < chat.js
//
// 环境变量：
//   BASE_URL  站点地址          API_KEY  压测用的令牌（建议单独建一个，压完删除）
//   MODEL     模型，默认 gpt-4o-mini（配合 mock-upstream.py 只按内置价格扣压测令牌的额度，不花上游的钱）
//   VUS       并发用户数，默认 50    DURATION  持续时间，默认 1m
//   STREAM    是否流式，默认 true
//   RESOLVE   可选，直接压某个节点：填节点 IP，绕过 DNS（证书仍按域名校验）
import http from 'k6/http';
import { check } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const BASE_URL = __ENV.BASE_URL || 'https://api.example.com';
const host = BASE_URL.replace(/^https?:\/\//, '').replace(/\/.*$/, '');
const stream = (__ENV.STREAM || 'true') === 'true';

export const options = {
  vus: Number(__ENV.VUS || 50),
  duration: __ENV.DURATION || '1m',
  insecureSkipTLSVerify: __ENV.INSECURE === 'true',
  hosts: __ENV.RESOLVE ? { [host.split(':')[0]]: __ENV.RESOLVE } : {},
  thresholds: {
    http_req_failed: ['rate<0.01'],      // 失败率低于 1%
    http_req_waiting: ['p(95)<3000'],    // 95% 的请求 3 秒内开始返回
  },
};

const ok = new Rate('chat_ok');
const firstByte = new Trend('chat_first_byte', true);

export default function () {
  const res = http.post(`${BASE_URL}/v1/chat/completions`, JSON.stringify({
    model: __ENV.MODEL || 'gpt-4o-mini',
    stream,
    messages: [{ role: 'user', content: '你好，做个压测' }],
  }), {
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${__ENV.API_KEY}` },
    timeout: '120s',
  });
  firstByte.add(res.timings.waiting);
  ok.add(check(res, {
    'status 200': (r) => r.status === 200,
    'has content': (r) => (r.body || '').includes(stream ? '[DONE]' : 'choices'),
  }));
}
