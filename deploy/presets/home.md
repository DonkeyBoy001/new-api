# {{SITE_NAME}}

**一个账号，同时用上 GPT、Claude 和 Gemini。** 支付宝、微信充值，按量计费，用多少扣多少，余额不过期。

[开始聊天]({{CHAT_URL}}) · [注册账号]({{SITE_URL}}/sign-up) · [模型和价格]({{SITE_URL}}/pricing) · [使用教程]({{SITE_URL}}/about)

---

## 为什么选我们

- **官方渠道**：直连 OpenAI、Anthropic、Google 官方接口，不掺杂逆向和低价号池，回答质量和官方一致
- **价格透明**：每个模型的价格都在 [模型广场]({{SITE_URL}}/pricing) 公示，每一次调用的消耗都能在「使用日志」里查到
- **国内直连**：香港机房，国内访问不需要额外工具
- **新模型及时上架**：GPT-6、Claude Opus 5.5、Gemini 4 等主流模型都可以用

## 两种用法

### 💬 网页聊天：不需要懂技术

1. [注册]({{SITE_URL}}/sign-up)并登录，新用户赠送体验额度
2. 打开 [网页聊天]({{CHAT_URL}})，或在控制台点「聊天」，密钥会自动填好
3. 在对话框里选择模型，直接开始聊天

### 🧑‍💻 开发者 API：一个地址，三家协议

在「令牌」页面创建 API Key，然后把客户端的接口地址改成：

| 用途 | 接口地址 |
| --- | --- |
| OpenAI 兼容（Cursor、Cherry Studio、Codex、各类 SDK） | `{{SITE_URL}}/v1` |
| Anthropic 协议（Claude Code 等） | `{{SITE_URL}}` |
| Gemini 协议 | `{{SITE_URL}}` |

```bash
curl {{SITE_URL}}/v1/chat/completions \
  -H "Authorization: Bearer 你的Key" \
  -H "Content-Type: application/json" \
  -d '{"model": "gpt-6.2-sol", "messages": [{"role": "user", "content": "你好"}]}'
```

各种客户端的详细设置见 [使用教程]({{SITE_URL}}/about)。

---

## 充值与计费

- **支付宝**、**微信支付**充值，小额起充，大额充值有折扣；也可以使用兑换码
- 余额按人民币显示，付多少到账多少，**永久有效**
- 按每次调用实际消耗的 token 扣费；命中缓存的部分按官方缓存价计费，更便宜
- 每日签到领额度，邀请好友注册双方都有奖励

## 使用须知

请遵守中华人民共和国及服务所在地的法律法规，不得利用本站生成违法违规内容。违规账号将被封禁，余额不予退还。详见 [用户协议]({{SITE_URL}}/user-agreement) 和 [隐私政策]({{SITE_URL}}/privacy-policy)。

客服：{{SUPPORT_CONTACT}}
