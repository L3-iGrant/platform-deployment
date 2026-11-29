#!/usr/bin/env python3
"""Checks the Data Verifier app option (api.verifierApp) in one "helm template" output.

Usage: check_verifier_app.py <render.yaml> <case>

The cases (docs/exposure.md, "The Data Verifier app"):
  off         api.verifierApp.enabled false (the default), any exposure: the
              wallet host has only its rule to the wallet service, as before
              the option, and no api file has a VerifierApp section
  gatewayAPI  the option on, with an HTTPRoute for each host: the wallet host
              has the rule of the wallet service and the nine rules of the
              app to the gateway Service, with the methods and the paths of
              the table below
  ingress     the option on, with an Ingress for each host: the wallet host
              has the path of the wallet service and the seven paths of the
              app to the gateway Service
  none        the option on, with exposure none: no Ingress and no HTTPRoute
  identity    the identity of tests/values/verifier-app-identity.yaml (the identity values only) and no api.verifierApp.enabled, any
              exposure: the wallet host as in "off", and the api and webhook
              files have VerifierApp with these three values only, the
              section of the chart before the option
  partial     the option on with androidPackageName com.example.verifier,
              with an HTTPRoute for each host: the rules of "gatewayAPI", and
              VerifierApp with this package name and the chart values of the
              iGrant.io Data Verifier app for the other identity values

With the option on and no identity in the values, the api and webhook files
have VerifierApp with the identity of the iGrant.io Data Verifier app and
linkBaseUrl (the wallet host URL). No case has the key "enabled" in
VerifierApp (the api stops at an unknown key).

The precedence: the script sends requests through a model of the route
selection and checks the Service of each request. Each path of the app must
win over the "/" rule of the wallet service, and the paths that the app does
not use (the list of the verifications, DELETE, /response, /revalidation)
must stay on the wallet service.
- Gateway API, as Envoy Gateway does it (internal/gatewayapi/sort.go of
  envoyproxy/gateway: Exact > RegularExpression > PathPrefix, then the
  longer path; "/" counts 0). A method match must be equal. Envoy matches a
  regular expression with the whole path, without the query string. A
  PathPrefix matches whole path elements, and a trailing "/" is ignored
  (Gateway API, PathMatchPathPrefix).
- Ingress, as ingress-nginx does it (internal/ingress/controller/location.go
  of kubernetes/ingress-nginx, updateServerLocations: a Prefix /a becomes
  the locations "/a/" and "= /a"; an Exact path is "= /a"). nginx uses an
  exact location first, else the longest prefix location. The Ingress API
  has no method match and no match of one path segment, so the Ingress
  sends more requests to the gateway than the Gateway API rules: the script
  checks that list too, so that a change of it is visible.
"""

import re
import sys

import yaml

RELEASE = "t"
WALLET_HOST = "wallet.example.org"
WALLET_SERVICE = f"{RELEASE}-wallet-service"
GATEWAY_SERVICE = f"{RELEASE}-gateway"
LOGIN = "/v4/onboard/platform/verifier-app/login"
VERIFICATIONS = "/v4/config/ows/verifier/verifications"
SEGMENT = "^%s/[^/]+$"
# The nine rules of the app (method, path match type, value).
GATEWAY_API_RULES = {
    ("GET", "Exact", "/.well-known/assetlinks.json"),
    ("GET", "Exact", "/.well-known/apple-app-site-association"),
    ("GET", "RegularExpression", SEGMENT % LOGIN),
    ("POST", "RegularExpression", SEGMENT % LOGIN),
    ("DELETE", "Exact", "/v4/onboard/platform/verifier-app/session"),
    ("GET", "Exact", "/v4/service/platform/organisation"),
    ("GET", "Exact", "/v4/config/ows/verifier/presentation-definitions"),
    ("POST", "Exact", VERIFICATIONS),
    ("GET", "RegularExpression", SEGMENT % VERIFICATIONS),
}
# The seven paths of the app on an Ingress (path, pathType).
INGRESS_PATHS = {
    ("/.well-known/assetlinks.json", "Exact"),
    ("/.well-known/apple-app-site-association", "Exact"),
    (LOGIN, "Prefix"),
    ("/v4/onboard/platform/verifier-app/session", "Exact"),
    ("/v4/service/platform/organisation", "Exact"),
    ("/v4/config/ows/verifier/presentation-definitions", "Exact"),
    (VERIFICATIONS, "Prefix"),
}
# The requests of the app: each goes to the gateway.
APP_REQUESTS = [
    ("GET", "/.well-known/assetlinks.json"),
    ("GET", "/.well-known/apple-app-site-association"),
    ("GET", f"{LOGIN}/token-1"),
    ("POST", f"{LOGIN}/token-1"),
    ("DELETE", "/v4/onboard/platform/verifier-app/session"),
    ("GET", "/v4/service/platform/organisation"),
    ("GET", "/v4/config/ows/verifier/presentation-definitions"),
    ("POST", VERIFICATIONS),
    ("GET", f"{VERIFICATIONS}/verification-1"),
]
# Requests that stay on the wallet service with every exposure: the routes
# of the wallet (also below /.well-known/), and the gateway routes next to
# the paths of the app (the public images of the api).
WALLET_REQUESTS = [
    ("GET", "/.well-known/openid-credential-issuer/organisation/org-1/service/version-01"),
    ("GET", "/.well-known/oauth-authorization-server/organisation/org-1/service/wallet-provider"),
    ("POST", "/organisation/org-1/service/wallet-provider/nonce"),
    ("GET", "/organisation/org-1/service/revocation-statuslists/list-1"),
    ("GET", "/v4/service/platform/organisation/logoimage"),
    ("GET", "/v4/service/platform/image/image-1"),
    ("GET", "/v4/config/ows/verifier/presentation-definitions/definition-1"),
    ("GET", f"{VERIFICATIONS}-other"),
    ("GET", "/v4/onboard/platform/verifier-app/session/x"),
    ("GET", "/v4/config/ows/holder/credentials"),
]
# Requests that the app does not make. The Gateway API rules keep them on
# the wallet service; an Ingress sends them to the gateway,
# because it cannot match the method or one path segment (the gateway
# checks the credential and the scope of each route).
NOT_APP_REQUESTS = [
    ("GET", VERIFICATIONS),
    ("DELETE", f"{VERIFICATIONS}/verification-1"),
    ("POST", f"{VERIFICATIONS}/verification-1/response"),
    ("POST", f"{VERIFICATIONS}/verification-1/revalidation"),
    ("GET", f"{VERIFICATIONS}/verification-1/x"),
    ("POST", "/v4/config/ows/verifier/presentation-definitions"),
    ("GET", f"{LOGIN}/token-1/x"),
    ("GET", LOGIN),
    ("PUT", f"{LOGIN}/token-1"),
    ("GET", "/v4/onboard/platform/verifier-app/session"),
    ("POST", "/v4/service/platform/organisation"),
]
VERIFIER_APP = {
    "androidPackageName": "io.igrant.verifier",
    "androidSha256CertFingerprints": [
        "EC:38:6A:78:CC:55:16:18:EF:CD:9D:47:26:58:73:54:5C:B4:F2:8C:5A:96:F2:D2:88:F4:07:62:4F:FE:0E:9E",
        "94:79:08:1B:20:4F:A9:79:29:00:C4:F5:D8:05:D8:29:5C:BD:27:35:95:2C:E8:FD:D6:66:90:49:76:B7:DA:E9",
    ],
    "appleAppIds": ["Y9726WB7V8.io.igrant.verifier"],
    "linkBaseUrl": f"https://{WALLET_HOST}",
}
# The section of each case: the identity of the values without the option
# (no linkBaseUrl), or the chart identity for the empty identity values.
EXPECTED = {
    "off": None,
    "identity": {key: value for key, value in VERIFIER_APP.items() if key != "linkBaseUrl"},
    "partial": {**VERIFIER_APP, "androidPackageName": "com.example.verifier"},
}
# The routes of each case.
ROUTES = {"identity": "off", "partial": "gatewayAPI"}


def prefix_matches(prefix: str, path: str) -> bool:
    """A Gateway API PathPrefix: whole path elements, a trailing "/" ignored."""
    prefix = prefix.rstrip("/")
    return prefix == "" or path == prefix or path.startswith(prefix + "/")


def gateway_api_service(rules: list, method: str, path: str) -> str:
    """The Service of a request in the HTTPRoute rules, as Envoy Gateway selects it."""
    rank = {"Exact": 3, "RegularExpression": 2, "PathPrefix": 1}
    best = None
    for rule in rules:
        for match in rule.get("matches", []):
            kind = match["path"]["type"]
            value = match["path"]["value"]
            if match.get("method") not in (None, method):
                continue
            if kind == "Exact":
                hit = path == value
            elif kind == "RegularExpression":
                hit = re.fullmatch(value, path) is not None
            else:
                hit = prefix_matches(value, path)
            if not hit:
                continue
            length = 0 if (kind == "PathPrefix" and value == "/") else len(value)
            key = (rank[kind], length)
            if best is None or key > best[0]:
                best = (key, rule["backendRefs"][0]["name"])
    return best[1] if best else ""


def ingress_service(paths: list, path: str) -> str:
    """The Service of a request in the Ingress paths, as ingress-nginx and nginx select it."""
    exact, prefixes = {}, {}
    for item in paths:
        service = item["backend"]["service"]["name"]
        if item["pathType"] == "Exact":
            exact[item["path"]] = service
    for item in paths:
        service = item["backend"]["service"]["name"]
        value = item["path"]
        if item["pathType"] != "Prefix":
            continue
        if value == "/":
            prefixes["/"] = service
            continue
        prefixes[value if value.endswith("/") else value + "/"] = service
        exact.setdefault(value, service)
    if path in exact:
        return exact[path]
    found = [prefix for prefix in prefixes if path.startswith(prefix)]
    return prefixes[max(found, key=len)] if found else ""


def main() -> int:
    path, case = sys.argv[1:3]
    with open(path, encoding="utf-8") as handle:
        docs = [d for d in yaml.safe_load_all(handle) if d]
    failures: list[str] = []

    def check(condition: bool, message: str) -> None:
        if not condition:
            failures.append(message)

    def find(kind: str, name: str):
        return next((d for d in docs if d.get("kind") == kind and d["metadata"]["name"] == name), None)

    # The VerifierApp section of the api and webhook files, and no other file.
    api = find("ConfigMap", f"{RELEASE}-api") or {"data": {}}
    want = EXPECTED.get(case, VERIFIER_APP)
    for key in ("api.yaml", "webhook.yaml"):
        config = yaml.safe_load(api["data"].get(key, "")) or {}
        got = config.get("VerifierApp")
        check(got == want, f"{key} has VerifierApp {got!r}, not {want!r}")
    case = ROUTES.get(case, case)
    for doc in docs:
        if doc.get("kind") == "ConfigMap" and doc["metadata"]["name"] != f"{RELEASE}-api":
            check("VerifierApp" not in str(doc.get("data")), f"ConfigMap {doc['metadata']['name']} has VerifierApp")

    routes = {d["metadata"]["name"]: d for d in docs if d.get("kind") == "HTTPRoute"}
    ingresses = {d["metadata"]["name"]: d for d in docs if d.get("kind") == "Ingress"}
    # The api and dashboard hosts never change: one rule to their Service.
    for name, service in ((f"{RELEASE}-api", GATEWAY_SERVICE), (f"{RELEASE}-dashboard", f"{RELEASE}-dashboard")):
        if name in routes:
            rules = routes[name]["spec"]["rules"]
            check(len(rules) == 1 and rules[0]["backendRefs"][0]["name"] == service, f"HTTPRoute {name} has other rules")
        if name in ingresses:
            paths = ingresses[name]["spec"]["rules"][0]["http"]["paths"]
            check(len(paths) == 1 and paths[0]["backend"]["service"]["name"] == service, f"Ingress {name} has other paths")

    wallet_route = routes.get(WALLET_SERVICE)
    wallet_ingress = ingresses.get(WALLET_SERVICE)
    if case == "none":
        check(not routes and not ingresses, "an Ingress or an HTTPRoute is rendered with exposure none")
    elif case == "off":
        check((wallet_route is None) != (wallet_ingress is None), "the wallet host has no route, or two")
        if wallet_route:
            rules = wallet_route["spec"]["rules"]
            check(len(rules) == 1 and rules[0]["matches"] == [{"path": {"type": "PathPrefix", "value": "/"}}]
                  and rules[0]["backendRefs"] == [{"name": WALLET_SERVICE, "port": 80}],
                  f"the wallet HTTPRoute has the rules {rules}, not only PathPrefix / to {WALLET_SERVICE}")
        if wallet_ingress:
            paths = wallet_ingress["spec"]["rules"][0]["http"]["paths"]
            check(len(paths) == 1 and paths[0]["path"] == "/" and paths[0]["pathType"] == "Prefix"
                  and paths[0]["backend"]["service"]["name"] == WALLET_SERVICE,
                  f"the wallet Ingress has the paths {paths}, not only Prefix / to {WALLET_SERVICE}")
    elif case == "gatewayAPI":
        check(wallet_route is not None and not ingresses, "the wallet host has no HTTPRoute, or there is an Ingress")
        rules = (wallet_route or {"spec": {"rules": []}})["spec"]["rules"]
        check(bool(rules) and rules[0]["matches"] == [{"path": {"type": "PathPrefix", "value": "/"}}]
              and rules[0]["backendRefs"] == [{"name": WALLET_SERVICE, "port": 80}],
              "the first rule of the wallet HTTPRoute is not PathPrefix / to the wallet service")
        app_rules = rules[1:]
        got = [(m.get("method"), m["path"]["type"], m["path"]["value"]) for rule in app_rules for m in rule["matches"]]
        check(len(app_rules) == 9 and all(len(rule["matches"]) == 1 for rule in app_rules),
              f"the wallet HTTPRoute has {len(app_rules)} rules of the app, not 9 with one match each")
        check(sorted(got) == sorted(GATEWAY_API_RULES), f"the rules of the app are {sorted(got)}")
        for rule in app_rules:
            check(rule["backendRefs"] == [{"name": GATEWAY_SERVICE, "port": 80}], f"a rule of the app goes to {rule['backendRefs']}")
            check(rule.get("timeouts") == rules[0].get("timeouts"), "a rule of the app has other timeouts than the wallet rule")
        for method, request in APP_REQUESTS:
            service = gateway_api_service(rules, method, request)
            check(service == GATEWAY_SERVICE, f"{method} {request} goes to {service or 'no Service'}, not the gateway")
        for method, request in WALLET_REQUESTS + NOT_APP_REQUESTS:
            service = gateway_api_service(rules, method, request)
            check(service == WALLET_SERVICE, f"{method} {request} goes to {service or 'no Service'}, not the wallet service")
    elif case == "ingress":
        check(wallet_ingress is not None and not routes, "the wallet host has no Ingress, or there is an HTTPRoute")
        paths = (wallet_ingress or {"spec": {"rules": [{"http": {"paths": []}}]}})["spec"]["rules"][0]["http"]["paths"]
        check(bool(paths) and paths[0]["path"] == "/" and paths[0]["pathType"] == "Prefix"
              and paths[0]["backend"]["service"]["name"] == WALLET_SERVICE,
              "the first path of the wallet Ingress is not Prefix / to the wallet service")
        app_paths = paths[1:]
        got = {(item["path"], item["pathType"]) for item in app_paths}
        check(len(app_paths) == 7 and got == INGRESS_PATHS, f"the paths of the app are {sorted(got)}")
        for item in app_paths:
            backend = item["backend"]["service"]
            check(backend == {"name": GATEWAY_SERVICE, "port": {"number": 80}}, f"the path {item['path']} goes to {backend}")
        for method, request in APP_REQUESTS + NOT_APP_REQUESTS:
            service = ingress_service(paths, request)
            check(service == GATEWAY_SERVICE, f"{method} {request} goes to {service or 'no Service'}, not the gateway")
        for method, request in WALLET_REQUESTS:
            service = ingress_service(paths, request)
            check(service == WALLET_SERVICE, f"{method} {request} goes to {service or 'no Service'}, not the wallet service")
    else:
        check(False, f"unknown case {case}")

    for failure in failures:
        print(failure)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
