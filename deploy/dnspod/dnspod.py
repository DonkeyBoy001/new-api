"""DNSPod 解析管理和节点故障自动摘除。

  python dnspod.py list                         列出主站域名的 A 记录
  python dnspod.py add <IP> [--line 境外]        添加一条 A 记录（加新节点时用）
  python dnspod.py enable|disable <记录 ID>      手动启用 / 暂停一条记录
  python dnspod.py remove <IP>                  删除指向这个 IP 的所有 A 记录（下线坏掉的节点时用）
  python dnspod.py watch                        持续检查每个节点，故障时暂停它的解析，恢复后自动启用

环境变量（从 deploy/.env 读取）：
  DOMAIN                     主站域名，例如 api.example.com
  TENCENTCLOUD_SECRET_ID/KEY 只有 DNSPod 权限的腾讯云 API 密钥
  WATCH_INTERVAL             检查间隔秒数，默认 20
  WATCH_FAIL_COUNT           连续失败多少次判定故障，默认 3
  WATCH_RECOVER_COUNT        连续成功多少次判定恢复，默认 3
  ALERT_WEBHOOK              告警地址，支持企业微信、飞书、钉钉机器人，其他地址按 {"text": ...} 发送

安全规则：
  - 只自动启用被本程序暂停的记录，你手动暂停的记录不会被它打开
  - 同一线路只剩最后一条启用的记录时，不会暂停它（暂停后这条线路的用户就完全解析不到了），只告警
  - 所有节点同时检查失败时，多半是本机网络问题，只告警不改解析
"""
import json
import os
import socket
import ssl
import sys
import time
import urllib.request
import http.client

from tencentcloud.common import credential
from tencentcloud.common.exception.tencent_cloud_sdk_exception import TencentCloudSDKException
from tencentcloud.common.profile.client_profile import ClientProfile
from tencentcloud.common.profile.http_profile import HttpProfile
from tencentcloud.dnspod.v20210323 import dnspod_client, models

STATE_FILE = os.environ.get("WATCH_STATE_FILE", "/state/disabled-by-watcher.json")


def split_domain(fqdn):
    """api.example.com -> ("example.com", "api")；不支持 .com.cn 这类二级后缀以外的复杂情况时可设置 DNS_ZONE"""
    zone = os.environ.get("DNS_ZONE")
    if zone:
        sub = fqdn[: -len(zone)].rstrip(".") or "@"
        return zone, sub
    parts = fqdn.split(".")
    n = 3 if len(parts) > 2 and parts[-2] in ("com", "net", "org", "gov", "edu") and len(parts[-1]) == 2 else 2
    return ".".join(parts[-n:]), ".".join(parts[:-n]) or "@"


def client():
    cred = credential.Credential(os.environ["TENCENTCLOUD_SECRET_ID"], os.environ["TENCENTCLOUD_SECRET_KEY"])
    http_profile = HttpProfile(endpoint=os.environ.get("DNSPOD_ENDPOINT", "dnspod.tencentcloudapi.com"),
                               protocol=os.environ.get("DNSPOD_PROTOCOL", "https"))
    return dnspod_client.DnspodClient(cred, "", ClientProfile(httpProfile=http_profile))


def call(method, req_cls, **params):
    req = req_cls()
    req.from_json_string(json.dumps(params))
    return json.loads(getattr(client(), method)(req).to_json_string())


def list_records():
    zone, sub = split_domain(os.environ["DOMAIN"])
    resp = call("DescribeRecordList", models.DescribeRecordListRequest,
                Domain=zone, Subdomain=sub, RecordType="A", ErrorOnEmpty="no", Limit=3000)
    return [r for r in resp.get("RecordList") or [] if r.get("Type") == "A"]


def set_status(record_id, status):
    zone, _ = split_domain(os.environ["DOMAIN"])
    call("ModifyRecordStatus", models.ModifyRecordStatusRequest, Domain=zone, RecordId=int(record_id), Status=status)


def add_record(ip, line):
    zone, sub = split_domain(os.environ["DOMAIN"])
    for r in list_records():
        if r["Value"] == ip and r["Line"] == line:
            print(f"已存在：{sub}.{zone} {line} -> {ip}（记录 {r['RecordId']}）")
            return
    resp = call("CreateRecord", models.CreateRecordRequest, Domain=zone, SubDomain=sub, RecordType="A",
                RecordLine=line, Value=ip, TTL=int(os.environ.get("DNS_TTL", "600")))
    print(f"已添加：{sub}.{zone} {line} -> {ip}（记录 {resp.get('RecordId')}）")


def remove_records(ip):
    zone, _ = split_domain(os.environ["DOMAIN"])
    found = [r for r in list_records() if r["Value"] == ip]
    for r in found:
        call("DeleteRecord", models.DeleteRecordRequest, Domain=zone, RecordId=int(r["RecordId"]))
        print(f"已删除：{r['Line']} -> {ip}（记录 {r['RecordId']}）")
    if not found:
        print(f"没有指向 {ip} 的记录")


def check_node(ip, host, timeout=10):
    """按域名（SNI 和证书校验）访问指定 IP 的 /api/status"""
    ctx = ssl.create_default_context()
    if os.environ.get("WATCH_INSECURE") == "true":  # 仅本地测试用
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
    port = int(os.environ.get("WATCH_PORT", "443"))
    try:
        sock = socket.create_connection((ip, port), timeout=timeout)
        conn = http.client.HTTPSConnection(host, port, timeout=timeout, context=ctx)
        conn.sock = ctx.wrap_socket(sock, server_hostname=host)
        conn.request("GET", "/api/status", headers={"Host": host, "User-Agent": "new-api-watch"})
        resp = conn.getresponse()
        body = resp.read(65536)
        conn.close()
        return resp.status == 200 and json.loads(body).get("success") is True
    except (OSError, ValueError, http.client.HTTPException):
        return False


def alert(text):
    print(time.strftime("%F %T"), text, flush=True)
    url = os.environ.get("ALERT_WEBHOOK")
    if not url:
        return
    text = f"[{os.environ.get('SITE_NAME', 'new-api')}] {text}"
    if "qyapi.weixin.qq.com" in url or "oapi.dingtalk.com" in url:
        payload = {"msgtype": "text", "text": {"content": text}}
    elif "feishu.cn" in url or "larksuite.com" in url:
        payload = {"msg_type": "text", "content": {"text": text}}
    else:
        payload = {"text": text}
    try:
        req = urllib.request.Request(url, json.dumps(payload).encode(), {"Content-Type": "application/json"})
        urllib.request.urlopen(req, timeout=10).read()
    except OSError as e:
        print("告警发送失败：", e, flush=True)


def load_state():
    try:
        with open(STATE_FILE) as f:
            return set(json.load(f))
    except (OSError, ValueError):
        return set()


def save_state(ids):
    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    with open(STATE_FILE, "w") as f:
        json.dump(sorted(ids), f)


def watch_once(fails, oks, ours):
    host = os.environ["DOMAIN"]
    fail_n = int(os.environ.get("WATCH_FAIL_COUNT", "3"))
    ok_n = int(os.environ.get("WATCH_RECOVER_COUNT", "3"))
    records = list_records()
    # 被手动暂停的记录不检查
    records = [r for r in records if r["Status"] == "ENABLE" or str(r["RecordId"]) in ours]
    if not records:
        return
    healthy = {}
    for r in records:
        healthy[r["RecordId"]] = check_node(r["Value"], host)
    if not any(healthy.values()) and len(records) > 1:
        if fails.get("_all", 0) == fail_n - 1:
            alert("所有节点同时检查失败，可能是监控所在机器的网络问题，未修改解析，请人工确认。")
        fails["_all"] = fails.get("_all", 0) + 1
        return
    fails["_all"] = 0
    for r in records:
        rid, ip, line = r["RecordId"], r["Value"], r["Line"]
        if healthy[rid]:
            fails[rid] = 0
            oks[rid] = oks.get(rid, 0) + 1
            if r["Status"] == "DISABLE" and str(rid) in ours and oks[rid] >= ok_n:
                set_status(rid, "ENABLE")
                ours.discard(str(rid))
                save_state(ours)
                alert(f"节点 {ip}（{line}）已恢复，已重新启用解析。")
            continue
        oks[rid] = 0
        fails[rid] = fails.get(rid, 0) + 1
        if r["Status"] != "ENABLE" or fails[rid] != fail_n:
            continue
        others = [o for o in records if o["Line"] == line and o["RecordId"] != rid
                  and o["Status"] == "ENABLE" and healthy.get(o["RecordId"])]
        if not others:
            alert(f"节点 {ip}（{line}）连续 {fail_n} 次检查失败！它是「{line}」线路唯一可用的记录，"
                  f"没有自动暂停，请尽快处理（例如在 DNSPod 把这条线路改到其他节点，或运行 add-node.sh 补一个节点）。")
            continue
        set_status(rid, "DISABLE")
        ours.add(str(rid))
        save_state(ours)
        alert(f"节点 {ip}（{line}）连续 {fail_n} 次检查失败，已暂停它的解析，用户会逐步切到同线路的其他节点。")


def watch():
    interval = int(os.environ.get("WATCH_INTERVAL", "20"))
    fails, oks, ours = {}, {}, load_state()
    alert(f"节点监控已启动，每 {interval} 秒检查一次 {os.environ['DOMAIN']} 的所有节点。")
    while True:
        try:
            watch_once(fails, oks, ours)
        except TencentCloudSDKException as e:
            print(time.strftime("%F %T"), "DNSPod 接口出错：", e, flush=True)
        time.sleep(interval)


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "list"
    if cmd == "list":
        for r in list_records():
            print(f"{r['RecordId']}\t{r['Line']}\t{r['Value']}\t{r['Status']}\tTTL {r['TTL']}")
    elif cmd == "add":
        line = argv[argv.index("--line") + 1] if "--line" in argv else "默认"
        add_record(argv[2], line)
    elif cmd in ("enable", "disable"):
        set_status(argv[2], cmd.upper())
        print("已" + ("启用" if cmd == "enable" else "暂停"), argv[2])
    elif cmd == "remove":
        remove_records(argv[2])
    elif cmd == "watch":
        watch()
    else:
        print(__doc__)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
