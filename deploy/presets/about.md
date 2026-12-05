# 使用教程与常见问题

{{SITE_NAME}} 为中文用户提供 GPT、Claude、Gemini 等主流大模型的统一接入，支持网页聊天和 API 调用。

- [第一步：注册和充值](#第一步注册和充值)
- [网页聊天](#网页聊天)
- [创建 API Key](#创建-api-key)
- [客户端设置](#客户端设置)：Cherry Studio、Cursor、Claude Code、Codex、Python、Node.js
- [常见问题](#常见问题)
- [充值与退款规则](#充值与退款规则)

---

## 第一步：注册和充值

1. 打开 [注册页面]({{SITE_URL}}/sign-up)，填写用户名、密码（和邮箱验证码）完成注册，新用户会自动获得体验额度
2. 体验额度用完后，进入控制台「钱包」，选择金额，用支付宝或微信付款，付款成功后余额立即到账
3. 有兑换码的，在「钱包」页面输入兑换码即可

## 网页聊天

不想折腾的话，直接用网页聊天：

1. 登录后在控制台左侧点「聊天」，会自动带着你的 Key 打开 [网页聊天]({{CHAT_URL}})
2. 在对话框上方选择模型，开始对话
3. 聊天记录保存在你自己的浏览器里，换电脑不会同步

**选模型建议**：日常问答、翻译用 `gpt-6.1-terra`、`gemini-3.5-flash-lite`、`claude-haiku-5-5`，便宜又快；写代码、写长文、复杂分析用 `claude-sonnet-5-5`、`gpt-6.2-sol`、`gemini-3.1-pro-preview`；最难的问题再用 `claude-opus-5-5`、`gpt-6.2-astra`、`claude-fable-5-2`。价格见 [模型广场]({{SITE_URL}}/pricing)。

## 创建 API Key

1. 控制台 →「令牌」→「添加令牌」
2. 名称随便填；可以设置额度上限和过期时间，防止 Key 泄露后被刷光余额
3. 创建后点「复制」，得到 `sk-` 开头的 Key

**请像保管密码一样保管 Key**，不要发到群里、不要提交到 GitHub。泄露后在「令牌」页面删除即可作废。

## 客户端设置

所有客户端都只需要改两样：**接口地址** 和 **API Key**。

| 协议 | 接口地址 |
| --- | --- |
| OpenAI 兼容 | `{{SITE_URL}}/v1` |
| Anthropic（Claude 原生） | `{{SITE_URL}}` |
| Gemini 原生 | `{{SITE_URL}}` |

### Cherry Studio / ChatBox 等桌面客户端

设置 → 模型服务 → 添加（类型选 OpenAI）→ API 地址填 `{{SITE_URL}}`（部分客户端要填到 `{{SITE_URL}}/v1`）→ 填入 Key → 点「管理」或「获取模型列表」添加需要的模型。

### Cursor

Settings → Models → OpenAI API Key 填入 Key，打开「Override OpenAI Base URL」，填 `{{SITE_URL}}/v1`，再在模型列表里添加模型名称（如 `gpt-6.2-sol`、`claude-sonnet-5-5`）。

### Claude Code

```bash
export ANTHROPIC_BASE_URL={{SITE_URL}}
export ANTHROPIC_AUTH_TOKEN=你的Key
claude
```

想固定模型可以再加 `export ANTHROPIC_MODEL=claude-sonnet-5-5`。写进 `~/.bashrc` 或 `~/.zshrc` 就不用每次设置。

### Codex 等 OpenAI 生态工具

```bash
export OPENAI_BASE_URL={{SITE_URL}}/v1
export OPENAI_API_KEY=你的Key
```

### Python

```python
from openai import OpenAI

client = OpenAI(base_url="{{SITE_URL}}/v1", api_key="你的Key")
resp = client.chat.completions.create(
    model="gpt-6.2-sol",
    messages=[{"role": "user", "content": "你好"}],
)
print(resp.choices[0].message.content)
```

用 Anthropic 官方 SDK：`anthropic.Anthropic(base_url="{{SITE_URL}}", api_key="你的Key")`。
用 Google GenAI SDK：`genai.Client(api_key="你的Key", http_options={"base_url": "{{SITE_URL}}"})`。

### Node.js

```javascript
import OpenAI from "openai";

const client = new OpenAI({ baseURL: "{{SITE_URL}}/v1", apiKey: "你的Key" });
const resp = await client.chat.completions.create({
  model: "claude-sonnet-5-5",
  messages: [{ role: "user", content: "你好" }],
});
console.log(resp.choices[0].message.content);
```

---

## 常见问题

**费用是怎么算的？**
按每次调用实际消耗的输入、输出 token 数和模型单价扣费，单价见 [模型广场]({{SITE_URL}}/pricing)（每百万 token 的价格）。命中缓存的输入按更低的缓存价计费；部分模型在输入特别长时按长上下文价计费，模型广场里有标注。每一笔消耗都能在「使用日志」里查到。

**大概能用多少？**
以 `claude-sonnet-5-5` 为例，一次问答（提问 1000 字、回答 1000 字，约各 1000 token）大约 ¥0.1；用 `gpt-6.1-terra` 大约 ¥0.05，用 `gemini-3.5-flash-lite` 大约 ¥0.02。多轮对话会把之前的内容一起发送，越聊越长单次就越贵，换话题时开新对话更省钱。

**报错「额度不足」怎么办？**
先到「钱包」充值。如果余额充足仍然报错，检查这个令牌是否设置了额度上限或已过期。

**报错「请求过于频繁」怎么办？**
为保证服务稳定，每个账号每分钟的请求次数有上限。稍等片刻再试；长期需要更高并发请联系客服。

**报错「模型不存在」或「无可用渠道」？**
模型名称要和模型广场里的完全一致（区分大小写、注意横杠和小数点）。

**网页聊天和 API 是同一个余额吗？**
是的，网页聊天用的就是你在本站的 Key，消耗从同一个账户余额里扣除。

**会保存我的对话内容吗？**
不会。网关只记录调用的模型、token 数量、费用和耗时，用于计费和排查问题。详见 [隐私政策]({{SITE_URL}}/privacy-policy)。

**可以开发票吗？**
暂不支持开具发票。

## 充值与退款规则

- 余额长期有效，不清零
- 账号内**未使用的余额**可以申请退款：联系客服并提供充值订单号，审核后原路退回，扣除支付通道手续费（一般 3% 左右）
- **已消耗的额度、赠送额度、签到和邀请奖励、兑换码额度不退**
- 因违反用户协议被封禁的账号，余额不予退还
- 充值后余额没有到账的，请保留付款截图联系客服，核实后补发

## 联系我们

客服：{{SUPPORT_CONTACT}}

---

本站基于开源项目 [New API](https://github.com/QuantumNous/new-api)（AGPL-3.0）搭建，修改后的源码见 [{{SOURCE_REPO}}]({{SOURCE_REPO}})。
