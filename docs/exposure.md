# Exposure

How the chart exposes the three hosts of the platform, which hosts are public in an on-premise installation, and what your ingress controller or Gateway must do.

[Back to the contents](../README.md#contents)

The chart exposes three services, each on its own host name (`api.host`, `organisationWallet.host`, `enterpriseDashboard.host`). `exposure.*` sets the exposure of all three; `<component>.exposure.*` overrides it for one:

| `exposure.type` | The chart creates | You give |
| --- | --- | --- |
| `ingress` (default) | A `networking.k8s.io/v1` Ingress for each host | `exposure.ingress.className`, the annotations of your controller, and the TLS Secret of each host (`<component>.exposure.tls.secretName`; empty: no TLS block) |
| `gatewayAPI` | A `gateway.networking.k8s.io/v1` HTTPRoute for each host | `exposure.gatewayAPI.parentRefs` (your Gateway: name, namespace, sectionName), and optional `timeouts` |
| `none` | Only the Services | Your own routes to the Services `<release>-gateway` (API host), `<release>-wallet-service` (wallet host) and `<release>-dashboard` (dashboard host), each on port 80 |

The chart does not decide which host is public: the IngressClass, the Gateway or your own route of each host does. The Service of the wallet's config role (`<release>-wallet-config`) never gets a route: only the gateway calls it, inside the cluster. Do not create a route to it.

The install docs use `profiles/exposure-envoy-gateway.yaml` with Envoy Gateway and the Gateway `platform` of `manifests/envoy-gateway/` (see [Prerequisites](prerequisites.md#envoy-gateway)).

## On-premise installation

An on-premise installation exposes only the service routes. Only the wallet host is public; the API host and the dashboard host stay on your internal network:

| Host or Service | Network | Values |
| --- | --- | --- |
| Wallet host (`<release>-wallet-service`) | Public | `organisationWallet.exposure`: your public IngressClass (`className`) or your public Gateway (`parentRefs`) |
| API host (`<release>-gateway`) | Internal | `api.exposure`: an internal IngressClass (`className`) or an internal Gateway (`parentRefs`); or `type: none` and your own internal route |
| Dashboard host (`<release>-dashboard`) | Internal | `enterpriseDashboard.exposure`: the same as the API host |
| `<release>-wallet-config` | In the cluster only | No route |

`profiles/exposure-on-premise.yaml` does this with two ingress-nginx controllers: the public IngressClass `nginx` for the wallet host, and the internal IngressClass `nginx-internal` for the other hosts. `nginx-internal` is the default `exposure.ingress.className`, so a host stays internal unless you name the public class. The admins open the dashboard from the internal network, and their browser calls the API host there. ingress-nginx was retired on 24 March 2026 and gets no security fixes; the profile stays for clusters that still run it. With the Gateway API, attach the wallet host to a public Gateway and the other hosts to an internal Gateway (`parentRefs`, see the table above).

The wallet host serves only the wallet's public routes: the wallet's service role has only the route group `service`. The configuration routes are in the config role, which has no route. With `api.verifierApp.enabled`, the wallet host also sends the paths of the Data Verifier app to the gateway (see [The Data Verifier app](#the-data-verifier-app)).

Some parts of the dashboard need internet access from the admins' browser: the docs links and guides, and the list of supported IAMs, come from `https://docs.igrant.io`, and the docs search uses `https://typesense.igrant.io`. Without internet access, only these parts do not work.

With network policies, `networkPolicy.ingressController` is the only source of traffic to the gateway, wallet service and dashboard pods. Give a selector that matches the pods of both controllers (the example selects the namespaces `ingress-nginx` and `ingress-nginx-internal`, and sets `matchLabels: null` to remove the default namespace label, see [Network policies](network-policies.md#the-values-that-you-must-set)).

### The routes of the phone app

In the wallet unit flow, the wallet app on a phone calls only the wallet host (`<wallet id>` is the wallet id of the wallet provider organisation):

| Route on the wallet host | Use |
| --- | --- |
| `GET` or `POST /organisation/<wallet id>/service/wallet-provider/nonce` | The wallet provider's nonce |
| `POST /organisation/<wallet id>/service/wallet-provider/wallet-unit/request`, `.../wallet-unit/request/batch` | Wallet unit registration and WIA requests |
| `POST /organisation/<wallet id>/service/wallet-provider/key-attestation` | Key attestations |
| `GET /organisation/<wallet id>/service/revocation-statuslists/<status list id>` | The status lists of the WIAs and the key attestations |
| `GET /.well-known/openid-credential-issuer/organisation/<wallet id>/service/version-01`, `GET /.well-known/oauth-authorization-server/organisation/<wallet id>/service/wallet-provider` | The wallet provider's metadata |

After that, the app uses issuers and verifiers on their own hosts.

### The limit of the API host

The chart exposes the API host as one path (`api.exposure.path`, default `/`) to the gateway. So the API host is either public with all gateway routes, or internal with all of them. With `api.exposure.type: none` you create the API host routes yourself, and the chart does not know which paths they make public. The Data Verifier app needs some gateway routes from the internet: `api.verifierApp.enabled` sends only these paths from the wallet host to the gateway, and the API host stays internal (see [The Data Verifier app](#the-data-verifier-app)).

### The Data Verifier app

The iGrant.io Data Verifier app is a phone app for the data verifier users of an organisation (dashboard: **Account**, **Data Verifier Users**). The app reads the presentation definitions, sends verification requests and reads their results. With `api.verifierApp.enabled: true` (default `false`), the app connects through the public wallet host, so the phones do not need your internal network:

- the api makes the login links of the data verifier users on `api.verifierApp.linkBaseUrl` (empty: the wallet host URL, `https://<organisationWallet.host>`). At the login, the app gets an API key with only the scopes `presentation-definitions:read`, `verifications:request` and `verifications:read`, and it sends all later calls to the host of the link;
- the api serves the app link files with the identity of the iGrant.io Data Verifier app: the chart uses its value for each identity value of `api.verifierApp` that you leave empty, so you set no app values;
- the wallet host sends the nine paths of the table to the gateway (`<release>-gateway`, port 80). Each other path of the wallet host stays on the wallet service.

Without `enabled`, the identity values work as before the option: when `api.verifierApp.androidPackageName` has a value, the api serves the app link files with your values on each host that goes to the gateway, and the login links stay on the API host (or on `linkBaseUrl` when it has a value). The wallet host then gets no rule of the app.

| Method | Path on the wallet host | Use | Credential |
| --- | --- | --- | --- |
| `GET` | `/.well-known/assetlinks.json` | The Android app link file (Android reads it) | None |
| `GET` | `/.well-known/apple-app-site-association` | The iOS app link file (the CDN of Apple reads it) | None |
| `GET` | `/v4/onboard/platform/verifier-app/login/<token>` | The login link in a browser: a redirect to the web page of the app. The token is not used | None |
| `POST` | `/v4/onboard/platform/verifier-app/login/<token>` | The login: the one-use token gives the API key of the app | The token |
| `DELETE` | `/v4/onboard/platform/verifier-app/session` | Disconnect: the app revokes its API key | The key of the app |
| `GET` | `/v4/service/platform/organisation` | The name and the images of the organisation | None |
| `GET` | `/v4/config/ows/verifier/presentation-definitions` | The list of the presentation definitions | `presentation-definitions:read` |
| `POST` | `/v4/config/ows/verifier/verifications` | A new verification request | `verifications:request` |
| `GET` | `/v4/config/ows/verifier/verifications/<verification id>` | The status and the result of one verification | `verifications:read` |

`<token>` and `<verification id>` are one path segment. These routes of the gateway are not in the table, and the wallet host does not send them to the gateway: `GET /v4/config/ows/verifier/verifications` (the list), `DELETE .../verifications/<verification id>`, `POST .../verifications/<verification id>/response` and `POST .../verifications/<verification id>/revalidation`.

The routes of each exposure type:

- `gatewayAPI`: the HTTPRoute of the wallet host gets one rule for each row of the table, with a method match and a match of the whole path. A fixed path has an `Exact` match. A path with an id has a `RegularExpression` match of one path segment, for example `^/v4/config/ows/verifier/verifications/[^/]+$`. These rules must win over the `PathPrefix` `/` rule of the wallet service. The Gateway API puts an `Exact` match before a `PathPrefix` match, but lets each implementation decide the place of a `RegularExpression` match (the comment of `HTTPRouteRule.matches` in the Gateway API). Envoy Gateway puts `Exact`, then `RegularExpression`, then `PathPrefix` (`internal/gatewayapi/sort.go` of Envoy Gateway), and Envoy compares a regular expression with the whole path, without the query string. With another implementation, for example kgateway, do the check below on a staging installation. If the `/` rule wins there, the requests of the two paths with an id go to the wallet service and get 404: the app cannot log in or read a result, but no other path opens.
- `ingress`: the Ingress API has no method match and no match of one path segment. So the Ingress of the wallet host gets 7 paths to the gateway: `Exact` for the fixed paths, and `Prefix` for `/v4/onboard/platform/verifier-app/login` and `/v4/config/ows/verifier/verifications`. ingress-nginx writes an `Exact` path as an exact location, and a `Prefix` path `/a` as the two locations `/a/` and `= /a` (`internal/ingress/controller/location.go` of ingress-nginx). nginx uses an exact location first, else the longest prefix, so these paths win over `/`. Do not set `nginx.ingress.kubernetes.io/use-regex` or `nginx.ingress.kubernetes.io/rewrite-target` on an Ingress of the wallet host: then ingress-nginx writes each path of the host as a regular expression of a prefix, which also matches longer paths. With an Ingress, the wallet host also sends these requests to the gateway: each other method of the 7 paths, the paths below `.../login/<token>/` and `.../verifications/<verification id>/`, and the list `GET /v4/config/ows/verifier/verifications`. The gateway has no route for most of them, and refuses the others for the key of the app because the key does not have their scope. The exception is the list: it needs `verifications:read`, which the key has. If the list must not be on the public host, use `gatewayAPI`.
- `none`: make the routes of the table yourself, with a method match and a match of the whole path for each row.

The gateway checks the credential and the scope of each request, as on the API host. These routes also accept the API keys and the admin logins of the organisations. So with the option on, a valid API key or admin login can call them from the internet.

The gateway finds the client address of these requests with the rule of the API host (`api.exposure.clientAddress`, for the IP allow-lists of the API keys and for the rate limits). So the proxy of the wallet host must set the same header, and replace a value that the client sends. When `api.exposure.clientAddress.header` has a value, the render stops if `organisationWallet.exposure.clientAddress.header` does not have the same value.

With network policies, no value changes: `networkPolicy.ingressController` already reaches the gateway.

Before you turn the option on:

1. Review the change with your security team: the public wallet host then also serves the paths of the table, and these routes accept the credentials above.
2. Tell iGrant.io the wallet hosts of your installations. The app opens a login link only for a host in its build, so a release of the app must name your hosts. Until then, the data verifier users scan the login link as a QR code (dashboard: **Account**, **Data Verifier Users**).
3. Make sure that the internet can read the two app link files on the wallet host, with no IP allow-list: Android and the CDN of Apple read them.

The check after `helm upgrade` (use your wallet host):

```bash
wallet=https://wallet.example.org
curl -s -o /dev/null -w '%{http_code}\n' "$wallet/.well-known/assetlinks.json"                        # 200: the api
curl -s -o /dev/null -w '%{http_code}\n' "$wallet/v4/onboard/platform/verifier-app/login/x"           # 301: the api (the browser link)
curl -s -o /dev/null -w '%{http_code}\n' "$wallet/v4/config/ows/verifier/verifications/x"             # 401: the gateway asks for a credential
curl -s -o /dev/null -w '%{http_code}\n' "$wallet/v4/config/ows/verifier/verifications"               # 404: the wallet service (gatewayAPI); 401 with an Ingress
```

A 404 on one of the first three lines means that the request went to the wallet service.

## What your proxy must do

Your proxy only routes the traffic: the platform does the CORS checks, the authentication and the rate limits. The chart sets no controller annotations. The exposure profiles (`profiles/exposure-*.yaml`) set what the platform needs:

- request bodies of up to 10 MiB (API and wallet hosts);
- requests of up to 60 seconds (the Envoy default is 15 seconds);
- server-sent event streams of up to 3900 seconds, without buffering (API host);
- the client address, for the rate limits and the IP allow-lists of the API keys;
- request headers of up to 16 KiB each (wallet host): other vendors' wallets and verifiers send JWTs with certificate chains in headers (`OAuth-Client-Attestation`, `OAuth-Client-Attestation-PoP`, `DPoP`);
- other vendors' requests unchanged: the headers, the bodies (`application/x-www-form-urlencoded`, `application/json`, `application/jwt`) and the paths below `/.well-known/`. A web application firewall or CDN rule that changes or refuses them breaks conformance with the specifications.

Each public host has its own client address rule (`api.exposure.clientAddress` and `organisationWallet.exposure.clientAddress`, see [The client address of each host](#the-client-address-of-each-host)). With the Gateway API, the client address needs a Gateway policy that sets the header `X-Real-IP` (for Envoy Gateway: `manifests/envoy-gateway/03-client-traffic-policy.yaml`, see [Prerequisites](prerequisites.md#step-5-the-client-address)). Set `clientAddress.header: X-Real-IP` of a host only together with such a policy. Without the policy, leave the header empty. Then every request has the address of a Gateway pod: the rate limits count all clients together, and an API key with `allowedIps` refuses every call.

## The settings for each controller

ingress-nginx was retired on 24 March 2026 and gets no security fixes; its column is for clusters that still run it.

| Need | ingress-nginx | Envoy Gateway, kgateway |
| --- | --- | --- |
| Request bodies of up to 10 MiB (API and wallet hosts) | `nginx.ingress.kubernetes.io/proxy-body-size: 16m` | No setting (a route has no body limit) |
| Requests of up to 60 s (wallet and dashboard hosts; the gateway of the API also waits 60 s) | No setting (the default `proxy-read-timeout` is 60 s) | `exposure.gatewayAPI.timeouts.request: 60s` (the Envoy default is 15 s: a slower request gets 504 "upstream request timeout") |
| Request headers of up to 16 KiB each (wallet host) | `large-client-header-buffers: "4 16k"` in the controller ConfigMap (the default `4 8k` refuses a longer header line with 400) | No setting (the Envoy default is 60 KiB for all headers) |
| Server-sent event streams of up to 3900 s (API host) | `proxy-read-timeout: "3900"`, `proxy-send-timeout: "3900"` | `api.exposure.timeouts.request: 3900s` |
| No buffering of the event streams (API host) | `proxy-buffering: "off"` | No setting (Envoy streams the response) |
| The client address for the rate limits and the IP allow-list of the API keys (`allowedIps`) | `clientAddress.header: X-Real-IP` of each host | `clientAddress.header: X-Real-IP` of each host, and a Gateway policy that sets `X-Real-IP` to the client address and replaces any value that the client sends (Envoy Gateway: `manifests/envoy-gateway/03-client-traffic-policy.yaml`; kgateway: a header policy of your Gateway that does the same) |
| The client address at the proxy | A load balancer in front of the controller passes on the client address (for example with the PROXY protocol: `use-proxy-protocol: "true"` in the controller configuration) | The same (Envoy Gateway: `proxyProtocol` in `manifests/envoy-gateway/03-client-traffic-policy.yaml`, see [A load balancer with the PROXY protocol](prerequisites.md#a-load-balancer-with-the-proxy-protocol)) |

`exposure-kgateway.yaml` has these settings except the client address header: add the header together with the policy of your Gateway.

## Switch from ingress-nginx to Envoy Gateway

1. Install Envoy Gateway, the Gateway `platform` and its certificate (see [Envoy Gateway](prerequisites.md#envoy-gateway)). The new load balancer has a new address, and both load balancers run for a while (check the quota of your cloud).
2. Run `helm upgrade` with `profiles/exposure-envoy-gateway.yaml` in place of the ingress-nginx profile. The chart replaces the Ingresses with HTTPRoutes. With network policies, the upgrade also moves `networkPolicy.ingressController` to the Envoy pods, so ingress-nginx stops reaching the platform at that moment: do steps 2 and 3 together.
3. Point the three host names to the address of the Gateway, and wait until the DNS change is visible.
4. Remove ingress-nginx.

## Proxies in front of the cluster

These routes on the wallet host answer with `Cache-Control: max-age=60` and a strong `ETag`:

- the issuer metadata routes (`/.well-known/openid-credential-issuer/...`, `/.well-known/oauth-authorization-server/...`, `/.well-known/jwt-vc-issuer/...`);
- the JWKS of an issuer (`/organisation/<wallet id>/service/<version>/jwks` and `/organisation/<wallet id>/service/jwks`).

A request with a matching `If-None-Match` gets 304 without a body. The chart and the exposure profiles set no cache rule. A CDN or proxy that caches these answers must keep the header `Vary: Accept` of the credential issuer metadata (`Accept: application/jwt` gives the signed metadata, with its own `ETag`). A metadata change then shows within 60 seconds in the wallet pods, plus the time that your cache keeps the answer.

## The client address of each host

The gateway, the api and the wallet use the address of the client: the gateway and the api for the rate limits and the IP allow-lists of the API keys (`allowedIps`), the wallet for the rate limit of its anonymous nonce routes and for its logs. Each public host has its own rule, because the hosts can be behind different proxies, for example a CDN only in front of the api host:

| Value | The services that use it |
| --- | --- |
| `api.exposure.clientAddress` | The gateway, the api core and the webhook handler (`ClientAddress` of their files) |
| `organisationWallet.exposure.clientAddress` | The service pods of the wallet (`client_address` of the file of the service role). The gateway calls the config pods and sends them the client address that it found |

The keys of a rule (the same rules in the gateway and in the wallet):

- `header`: the request header that your entry proxy sets to the address of its TCP peer and that a client cannot set, for example `X-Real-IP` (ingress-nginx, or the Envoy Gateway policy of the chart). Empty: the client address is the TCP peer of the pod (a proxy pod for every client).
- `trustedProxies`, `trustedProxyHeader`: the address ranges (CIDR) of the proxies in front of your entry proxy, for example the published ranges of a CDN, and the header in which they send the client address (for example `CF-Connecting-IP`). Set both or none.

The services never read `X-Forwarded-For`. Example: a CDN in front of the api host, and the wallet host with DNS only, both behind ingress-nginx:

```yaml
api:
  exposure:
    clientAddress:
      header: X-Real-IP
      trustedProxies: [173.245.48.0/20, 103.21.244.0/22, 2400:cb00::/32]
      trustedProxyHeader: CF-Connecting-IP
organisationWallet:
  exposure:
    clientAddress:
      header: X-Real-IP
```

The wallet rate-limits the anonymous nonce routes (the wallet provider's nonce and the credential issuer's `c_nonce`) per client address. One address, or one IPv6 /64 network, gets at most `organisationWallet.server.nonceRequestsPerMinute` requests (default 300) in 60 seconds; more get 429 with `Retry-After`. The proxy must see the client address (row "The client address at the proxy" above). Otherwise all clients have the address of the load balancer and share one limit. Behind a carrier NAT, many phones share one IPv4 address: keep the limit above their peak requests. You can also rate-limit at the ingress, with the same client address.
