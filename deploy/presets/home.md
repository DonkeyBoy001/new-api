# {{SITE_NAME}}

**一个账号，同时用上 GPT、Gemini 和 Claude。** 人民币充值，按量计费，用多少扣多少。

[开始聊天]({{CHAT_URL}}) · [注册账号]({{SITE_URL}}/sign-up) · [查看模型和价格]({{SITE_URL}}/pricing)

---

## 两种用法

### 💬 网页聊天：不需要懂技术

1. 注册并登录，新用户赠送体验额度
2. 打开 [网页聊天]({{CHAT_URL}})，或在控制台点「聊天」，密钥会自动填好
3. 在对话框里选择模型，直接开始聊天

### 🧑‍💻 开发者 API：一个地址，三家协议

在「令牌」页面创建 API Key，然后把客户端的地址改成下面这样：

| 用途 | 地址 |
| --- | --- |
| OpenAI 兼容（Cursor、Cherry Studio、各类 SDK） | `{{SITE_URL}}/v1` |
| Anthropic 协议（Claude Code 等） | `{{SITE_URL}}` |
| Gemini 协议 | `{{SITE_URL}}/v1beta` |

```bash
curl {{SITE_URL}}/v1/chat/completions \
  -H "Authorization: Bearer 你的Key" \
  -H "Content-Type: application/json" \
  -d '{"model": "模型名称", "messages": [{"role": "user", "content": "你好"}]}'
```

模型名称以 [模型广场]({{SITE_URL}}/pricing) 为准。

---

## 充值与计费

- 支持 **支付宝** 和 **微信支付**，也可以使用兑换码
- 按每次调用实际消耗的 token 扣费，每一笔都能在「使用日志」里查到
- 每日签到可领取额度，邀请好友注册双方都有奖励

## 使用须知

请遵守相关法律法规，不得利用本站生成违法违规内容。违规账号将被封禁且不予退款。

有问题请看 [关于本站]({{SITE_URL}}/about)，或联系客服：{{SUPPORT_CONTACT}}
