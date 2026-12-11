#!/usr/bin/env python3
"""用 App Store Connect API 设置内部测试：

1. 列出最近的构建版本与处理状态，缺出口合规的补上「不使用非豁免加密」
2. 没有内部测试群组就建一个（自动获得所有构建版本）
3. 把团队里的全部用户加进这个群组当测试员

环境变量：ASC_KEY_ID、ASC_ISSUER_ID、ASC_KEY_P8（文件路径）、BUNDLE_ID
需要 pyjwt[crypto]。
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com/v1"
GROUP_NAME = "内部测试"


def token():
    with open(os.environ["ASC_KEY_P8"]) as f:
        key = f.read()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


TOKEN = token()


def call(method, path, body=None, ok=(200, 201, 204)):
    url = path if path.startswith("http") else API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": "Bearer " + TOKEN, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            payload = json.loads(raw)
        except ValueError:
            payload = {"raw": raw.decode(errors="replace")}
        if e.code not in ok:
            return e.code, payload
        return e.code, payload


def errors(payload):
    return "; ".join(f"{x.get('title')}: {x.get('detail')}" for x in payload.get("errors", [])) or str(payload)


def mask(email):
    name, _, domain = email.partition("@")
    return (name[:2] + "***@" + domain) if domain else "***"


def main():
    bundle = os.environ["BUNDLE_ID"]
    st, r = call("GET", f"/apps?filter[bundleId]={bundle}")
    if st != 200 or not r.get("data"):
        sys.exit(f"找不到 Bundle ID 为 {bundle} 的 App（{st}）：{errors(r)}")
    app = r["data"][0]
    app_id = app["id"]
    print(f"App：{app['attributes']['name']}（{bundle}）")

    # 1. 构建版本
    st, r = call("GET", f"/builds?filter[app]={app_id}&sort=-uploadedDate&limit=10"
                        "&fields[builds]=version,uploadedDate,processingState,usesNonExemptEncryption,expired")
    builds = r.get("data", [])
    if not builds:
        print("还没有构建版本。上传后需要几分钟才会出现在这里。")
    for b in builds:
        a = b["attributes"]
        print(f"  构建 {a['version']}：{a['processingState']}，上传于 {a['uploadedDate']}"
              + ("，已过期" if a.get("expired") else ""))
        if a.get("usesNonExemptEncryption") is None and a["processingState"] == "VALID":
            st, r = call("PATCH", f"/builds/{b['id']}", {"data": {
                "type": "builds", "id": b["id"], "attributes": {"usesNonExemptEncryption": False}}})
            print("    已补出口合规：不使用非豁免加密" if st == 200 else f"    补出口合规失败（{st}）：{errors(r)}")
    processing = [b for b in builds if b["attributes"]["processingState"] == "PROCESSING"]

    # 2. 内部测试群组
    st, r = call("GET", f"/apps/{app_id}/betaGroups?limit=50")
    groups = [g for g in r.get("data", []) if g["attributes"].get("isInternalGroup")]
    if groups:
        group = groups[0]
        print(f"内部测试群组：{group['attributes']['name']}（已有）")
    else:
        st, r = call("POST", "/betaGroups", {"data": {
            "type": "betaGroups",
            "attributes": {"name": GROUP_NAME, "isInternalGroup": True, "hasAccessToAllBuilds": True},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
        if st != 201:
            sys.exit(f"建群组失败（{st}）：{errors(r)}")
        group = r["data"]
        print(f"内部测试群组：{GROUP_NAME}（新建，自动获得所有构建版本）")
    gid = group["id"]

    # 群组不是「所有构建版本」时，把有效的构建版本加进去
    if not group["attributes"].get("hasAccessToAllBuilds"):
        valid = [{"type": "builds", "id": b["id"]} for b in builds if b["attributes"]["processingState"] == "VALID"]
        if valid:
            st, r = call("POST", f"/betaGroups/{gid}/relationships/builds", {"data": valid}, ok=(204, 409))
            print("  已把构建版本加进群组" if st == 204 else f"  加构建版本（{st}）：{errors(r)}")

    # 3. 测试员：团队里的全部用户
    st, r = call("GET", "/users?limit=200")
    if st != 200:
        sys.exit(f"读取用户列表失败（{st}）：{errors(r)}")
    st2, r2 = call("GET", f"/betaGroups/{gid}/betaTesters?limit=200")
    have = {t["attributes"].get("email", "").lower() for t in r2.get("data", [])}
    for u in r["data"]:
        a = u["attributes"]
        email = a.get("username", "")
        if not email or email.lower() in have:
            print(f"  测试员 {mask(email)}：已在群组中")
            continue
        st, res = call("POST", "/betaTesters", {"data": {
            "type": "betaTesters",
            "attributes": {"email": email, "firstName": a.get("firstName") or "", "lastName": a.get("lastName") or ""},
            "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": gid}]}}}}, ok=(201, 409))
        if st == 201:
            print(f"  测试员 {mask(email)}：已加入")
        else:
            # 已经是别的群组的测试员：找到他，加进这个群组
            st3, r3 = call("GET", f"/betaTesters?filter[email]={urllib.request.quote(email)}")
            if r3.get("data"):
                tid = r3["data"][0]["id"]
                st4, r4 = call("POST", f"/betaGroups/{gid}/relationships/betaTesters",
                               {"data": [{"type": "betaTesters", "id": tid}]}, ok=(204, 409))
                print(f"  测试员 {mask(email)}：" + ("已加入" if st4 == 204 else f"加入失败（{st4}）：{errors(r4)}"))
            else:
                print(f"  测试员 {mask(email)}：加入失败（{st}）：{errors(res)}")

    print()
    if processing:
        print("有构建版本还在处理（PROCESSING）。处理完后会自动出现在 TestFlight App 里，不需要再运行这个工具。")
    else:
        print("完成。在手机上打开 TestFlight App（用同一个 Apple ID 登录）即可看到并安装。")


if __name__ == "__main__":
    main()
