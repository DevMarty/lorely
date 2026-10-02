import base64
import json
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import parse_qs, quote, unquote, urlencode, urlparse

import requests
from flask import Flask, Response, abort, request

app = Flask(__name__)

CONFIG_PATH = os.environ.get("CONFIG_PATH", "/app/subs.json")
BLOCK_BROWSER = os.environ.get("BLOCK_BROWSER", "true").lower() == "true"

DEFAULT_HEADERS = {
    "User-Agent": "v2rayN/7.0",
    "Accept": "text/plain,*/*",
}

# Эти query-параметры нужны только sub-hub.
# В upstream их прокидывать не надо.
INTERNAL_QUERY_PARAMS = {
    "part",
    "partSize",
    "limit",
    "tags",
}


# ----------------------------
# Base helpers
# ----------------------------

def load_config():
    with open(CONFIG_PATH, "r", encoding="utf-8") as f:
        return json.load(f)


def is_browser_or_bot(user_agent: str) -> bool:
    ua = user_agent.lower()

    blocked = [
        "mozilla",
        "chrome",
        "safari",
        "firefox",
        "edge",
        "opera",
        "googlebot",
        "yandexbot",
        "bingbot",
        "crawler",
        "spider",
        "bot",
    ]

    return any(x in ua for x in blocked)


def encode_base64(text: str) -> str:
    return base64.b64encode(text.encode("utf-8")).decode("utf-8")


def looks_like_base64(text: str) -> bool:
    clean = text.strip()

    if not clean:
        return False

    if "://" in clean:
        return False

    if clean.startswith("{") or clean.startswith("["):
        return False

    if "<html" in clean.lower() or "<!doctype html" in clean.lower():
        return False

    if len(clean) < 16:
        return False

    return re.fullmatch(r"[A-Za-z0-9+/=_\-\s]+", clean) is not None


def try_auto_decode_base64(text: str) -> str:
    clean = text.strip()

    if not looks_like_base64(clean):
        return clean

    try:
        normalized = clean.replace("-", "+").replace("_", "/")
        normalized = re.sub(r"\s+", "", normalized)

        missing_padding = len(normalized) % 4
        if missing_padding:
            normalized += "=" * (4 - missing_padding)

        decoded = base64.b64decode(normalized).decode("utf-8", errors="replace")

        if decoded.strip():
            return decoded.strip()
    except Exception:
        pass

    return clean


def build_upstream_url(upstream_url: str, query_args) -> str:
    query = {}

    for key, value in query_args.to_dict(flat=True).items():
        if key in INTERNAL_QUERY_PARAMS:
            continue

        query[key] = value

    if not query:
        return upstream_url

    separator = "&" if "?" in upstream_url else "?"
    return upstream_url + separator + urlencode(query)


def source_headers(source: dict) -> dict:
    headers = dict(DEFAULT_HEADERS)
    headers.update(source.get("headers", {}) or {})
    return {k: v for k, v in headers.items() if v}


def fetch_url(url: str, headers: dict) -> str:
    r = requests.get(
        url,
        timeout=30,
        headers=headers,
    )
    r.raise_for_status()
    return r.text


def response_headers():
    return {
        "Content-Type": "text/plain; charset=utf-8",
        "Cache-Control": "no-store",
        "X-Robots-Tag": "noindex, nofollow, noarchive, nosnippet",
    }


# ----------------------------
# Regex filters
# ----------------------------

def regex_any(patterns, value: str) -> bool:
    if not patterns:
        return False

    value = value or ""

    for pattern in patterns:
        try:
            if re.search(pattern, value, flags=re.IGNORECASE):
                return True
        except re.error:
            continue

    return False


def pass_include_exclude(value: str, include_patterns, exclude_patterns) -> bool:
    if include_patterns and not regex_any(include_patterns, value):
        return False

    if exclude_patterns and regex_any(exclude_patterns, value):
        return False

    return True


# ----------------------------
# Link parsing
# ----------------------------

def split_links(text: str) -> list[str]:
    links = []

    for line in text.splitlines():
        line = line.strip()

        if not line:
            continue

        if line.startswith("#"):
            continue

        if "://" not in line:
            continue

        links.append(line)

    return links


def parse_link(link: str) -> dict:
    raw = link.strip()

    result = {
        "raw": raw,
        "protocol": "",
        "remark": "",
        "server": "",
        "port": "",
        "security": "",
        "transport": "",
        "sni": "",
        "params": {},
    }

    if "://" not in raw:
        return result

    protocol = raw.split("://", 1)[0].lower()
    result["protocol"] = protocol

    parsed = urlparse(raw)

    result["server"] = parsed.hostname or ""
    result["port"] = str(parsed.port or "")

    if parsed.fragment:
        result["remark"] = unquote(parsed.fragment)

    query = parse_qs(parsed.query, keep_blank_values=True)
    params = {}

    for key, values in query.items():
        if not values:
            continue

        if len(values) == 1:
            params[key] = values[0]
        else:
            params[key] = values

    result["params"] = params
    result["security"] = params.get("security", "")
    result["transport"] = params.get("type", "") or params.get("network", "")
    result["sni"] = params.get("sni", "") or params.get("peer", "") or params.get("host", "")

    return result


def link_fingerprint(parsed: dict) -> str:
    params = parsed.get("params", {}) or {}

    important = {
        "protocol": parsed.get("protocol", ""),
        "server": parsed.get("server", ""),
        "port": parsed.get("port", ""),
        "security": parsed.get("security", ""),
        "transport": parsed.get("transport", ""),
        "sni": parsed.get("sni", ""),
        "uuid_or_user": "",
        "pbk": params.get("pbk", ""),
        "sid": params.get("sid", ""),
        "flow": params.get("flow", ""),
        "path": params.get("path", ""),
        "serviceName": params.get("serviceName", ""),
    }

    raw = parsed.get("raw", "")
    parsed_url = urlparse(raw)

    if parsed_url.username:
        important["uuid_or_user"] = unquote(parsed_url.username)

    return json.dumps(important, sort_keys=True, ensure_ascii=False)


def link_passes_filters(parsed: dict, filters: dict) -> bool:
    if not filters:
        return True

    checks = [
        (
            parsed.get("protocol", ""),
            filters.get("protocol_include", []),
            filters.get("protocol_exclude", []),
        ),
        (
            parsed.get("remark", ""),
            filters.get("remark_include", []),
            filters.get("remark_exclude", []),
        ),
        (
            parsed.get("server", ""),
            filters.get("server_include", []),
            filters.get("server_exclude", []),
        ),
        (
            parsed.get("sni", ""),
            filters.get("sni_include", []),
            filters.get("sni_exclude", []),
        ),
        (
            parsed.get("transport", ""),
            filters.get("transport_include", []),
            filters.get("transport_exclude", []),
        ),
        (
            parsed.get("raw", ""),
            filters.get("link_include", []),
            filters.get("link_exclude", []),
        ),
    ]

    for value, include_patterns, exclude_patterns in checks:
        if not pass_include_exclude(value, include_patterns, exclude_patterns):
            return False

    return True


# ----------------------------
# Xray JSON -> links parser
# ----------------------------

def urlencode_params(params: dict) -> str:
    clean_params = {}

    for key, value in params.items():
        if value is None:
            continue

        if isinstance(value, list):
            if len(value) == 0:
                continue
            clean_params[key] = ",".join(str(x) for x in value)
            continue

        if isinstance(value, dict):
            clean_params[key] = json.dumps(
                value,
                separators=(",", ":"),
                ensure_ascii=False,
            )
            continue

        if value == "":
            continue

        clean_params[key] = str(value)

    return urlencode(clean_params, safe=",:{}[]/")


def make_vless_link(outbound: dict, remark: str) -> str | None:
    settings = outbound.get("settings", {})
    stream = outbound.get("streamSettings", {})

    vnext = settings.get("vnext", [])
    if not vnext:
        return None

    server = vnext[0]
    users = server.get("users", [])
    if not users:
        return None

    address = server.get("address")
    port = server.get("port")
    user = users[0]
    uuid = user.get("id")

    if not address or not port or not uuid:
        return None

    network = stream.get("network", "tcp")
    security = stream.get("security", "none")

    params = {
        "encryption": user.get("encryption", "none"),
        "flow": user.get("flow", ""),
        "type": network,
        "security": security,
    }

    if network == "tcp":
        tcp_settings = stream.get("tcpSettings", {})
        header = tcp_settings.get("header", {})
        header_type = header.get("type")
        if header_type:
            params["headerType"] = header_type

    if network == "grpc":
        grpc_settings = stream.get("grpcSettings", {})
        params["serviceName"] = grpc_settings.get("serviceName", "")
        params["authority"] = grpc_settings.get("authority", "")
        params["mode"] = grpc_settings.get("mode", "")

    if network == "xhttp":
        xhttp_settings = stream.get("xhttpSettings", {})
        params["mode"] = xhttp_settings.get("mode", "")
        params["host"] = xhttp_settings.get("host", "")
        params["path"] = xhttp_settings.get("path", "")
        params["extra"] = xhttp_settings.get("extra", {})

    if security == "tls":
        tls = stream.get("tlsSettings", {})
        params["sni"] = tls.get("serverName", "")
        params["fp"] = tls.get("fingerprint", "")
        params["alpn"] = tls.get("alpn", [])

    if security == "reality":
        reality = stream.get("realitySettings", {})
        params["sni"] = reality.get("serverName", "")
        params["pbk"] = reality.get("publicKey", "")
        params["sid"] = reality.get("shortId", "")
        params["fp"] = reality.get("fingerprint", "")

    query = urlencode_params(params)
    name = quote(remark, safe="")

    return f"vless://{uuid}@{address}:{port}?{query}#{name}"


def make_trojan_link(outbound: dict, remark: str) -> str | None:
    settings = outbound.get("settings", {})
    stream = outbound.get("streamSettings", {})

    servers = settings.get("servers", [])
    if not servers:
        return None

    server = servers[0]
    address = server.get("address")
    port = server.get("port")
    password = server.get("password")

    if not address or not port or not password:
        return None

    network = stream.get("network", "tcp")
    security = stream.get("security", "tls")

    params = {
        "type": network,
        "security": security,
    }

    if security == "tls":
        tls = stream.get("tlsSettings", {})
        params["sni"] = tls.get("serverName", "")
        params["fp"] = tls.get("fingerprint", "")
        params["alpn"] = tls.get("alpn", [])

    query = urlencode_params(params)
    name = quote(remark, safe="")

    return f"trojan://{password}@{address}:{port}?{query}#{name}"


def make_hysteria2_link(outbound: dict, remark: str) -> str | None:
    settings = outbound.get("settings", {})
    stream = outbound.get("streamSettings", {})

    address = settings.get("address")
    port = settings.get("port")

    hysteria_settings = stream.get("hysteriaSettings", {})
    auth = hysteria_settings.get("auth")

    if not address or not port or not auth:
        return None

    tls = stream.get("tlsSettings", {})

    params = {
        "security": stream.get("security", "tls"),
        "sni": tls.get("serverName", ""),
        "fp": tls.get("fingerprint", ""),
        "alpn": tls.get("alpn", []),
    }

    finalmask = stream.get("finalmask")
    if finalmask:
        params["fm"] = finalmask

    query = urlencode_params(params)
    name = quote(remark, safe="")

    return f"hysteria2://{auth}@{address}:{port}?{query}#{name}"


def convert_outbound_to_link(outbound: dict, remark: str) -> str | None:
    protocol = outbound.get("protocol")

    if protocol == "vless":
        return make_vless_link(outbound, remark)

    if protocol == "trojan":
        return make_trojan_link(outbound, remark)

    if protocol == "hysteria":
        return make_hysteria2_link(outbound, remark)

    return None


def profile_passes_filters(profile_remark: str, filters: dict) -> bool:
    if not filters:
        return True

    return pass_include_exclude(
        profile_remark,
        filters.get("profile_remarks_include", []),
        filters.get("profile_remarks_exclude", []),
    )


def outbound_passes_filters(tag: str, protocol: str, filters: dict) -> bool:
    if not filters:
        return True

    if not pass_include_exclude(
        tag,
        filters.get("outbound_tag_include", []),
        filters.get("outbound_tag_exclude", []),
    ):
        return False

    if not pass_include_exclude(
        protocol,
        filters.get("outbound_protocol_include", []),
        filters.get("outbound_protocol_exclude", []),
    ):
        return False

    return True


def parser_xray_json_to_links(text: str, filters: dict) -> list[str]:
    data = json.loads(text)

    if isinstance(data, dict):
        profiles = [data]
    elif isinstance(data, list):
        profiles = data
    else:
        return []

    links = []
    global_counter = 1

    for profile in profiles:
        profile_remark = profile.get("remarks", "Xray JSON")

        if not profile_passes_filters(profile_remark, filters):
            continue

        outbounds = profile.get("outbounds", [])

        # Сначала собираем только поддерживаемые outbounds этого профиля.
        valid_outbounds = []

        for outbound in outbounds:
            tag = outbound.get("tag", "")
            protocol = outbound.get("protocol", "")

            if tag in ["direct", "block"]:
                continue

            if protocol in ["freedom", "blackhole"]:
                continue

            if protocol not in ["vless", "trojan", "hysteria"]:
                continue

            if not outbound_passes_filters(tag, protocol, filters):
                continue

            valid_outbounds.append(outbound)

        # Красивые имена:
        # 1 outbound  -> "Canada Wi-Fi"
        # 2+ outbound -> "Canada Wi-Fi", "Canada Wi-Fi (2)", "Canada Wi-Fi (3)"
        for profile_index, outbound in enumerate(valid_outbounds, start=1):
            if len(valid_outbounds) == 1:
                profile_part = profile_remark
            else:
                if profile_index == 1:
                    profile_part = profile_remark
                else:
                    profile_part = f"{profile_remark} ({profile_index})"

            remark = f"{global_counter}. {profile_part}"

            link = convert_outbound_to_link(outbound, remark)

            if link:
                links.append(link)
                global_counter += 1

    return links


def apply_parser(parser_name: str | None, text: str, filters: dict) -> list[str]:
    if not parser_name:
        return split_links(text)

    if parser_name == "xrayJsonToLinks":
        return parser_xray_json_to_links(text, filters)

    raise ValueError(f"Unknown parser: {parser_name}")


# ----------------------------
# Source processing
# ----------------------------

def process_source(source: dict, query_args) -> list[str]:
    filters = source.get("filters", {}) or {}
    parser_name = source.get("parser")

    if "links" in source:
        links = source.get("links", []) or []
    elif "link" in source:
        links = [source.get("link") or ""]
    elif "url" in source:
        upstream_url = build_upstream_url(source["url"], query_args)
        raw_text = fetch_url(upstream_url, source_headers(source))
        normalized_text = try_auto_decode_base64(raw_text)
        links = apply_parser(parser_name, normalized_text, filters)
    else:
        return []

    result = []

    for link in links:
        link = str(link).strip()

        if not link:
            continue

        parsed = parse_link(link)

        if not parsed.get("protocol"):
            continue

        if not link_passes_filters(parsed, filters):
            continue

        result.append(parsed["raw"])

    source_limit = source.get("limit")

    if isinstance(source_limit, int) and source_limit > 0:
        result = result[:source_limit]

    return result


def dedupe_links(links: list[str]) -> list[str]:
    result = []
    seen = set()

    for link in links:
        parsed = parse_link(link)
        fp = link_fingerprint(parsed)

        if fp in seen:
            continue

        seen.add(fp)
        result.append(link)

    return result


def apply_parting_and_limit(all_links: list[str], output: dict) -> list[str]:
    part_size = request.args.get("partSize") or output.get("partSize")
    requested_part = request.args.get("part")

    if part_size and requested_part:
        try:
            part_size = int(part_size)
            part_number = int(requested_part)
        except ValueError:
            raise ValueError("Invalid part or partSize")

        if part_size < 1 or part_number < 1:
            raise ValueError("Invalid part or partSize")

        start = (part_number - 1) * part_size
        end = start + part_size

        all_links = all_links[start:end]

    output_limit = request.args.get("limit") or output.get("limit")

    if output_limit:
        try:
            output_limit = int(output_limit)
        except ValueError:
            raise ValueError("Invalid limit")

        if output_limit > 0:
            all_links = all_links[:output_limit]

    return all_links


# ----------------------------
# Routes
# ----------------------------

def requested_source_tags(query_args) -> set[str]:
    tags = set()

    for value in query_args.getlist("tags"):
        for tag in value.split(","):
            tag = tag.strip().lower()
            if tag:
                tags.add(tag)

    return tags


@app.route("/health")
def health():
    return "ok\n"


@app.route("/<token>")
def mixed_subscription(token):
    incoming_user_agent = request.headers.get("User-Agent", "")

    if BLOCK_BROWSER and is_browser_or_bot(incoming_user_agent):
        abort(404)

    config = load_config()

    if token not in config:
        abort(404)

    item = config[token]

    sources = item.get("sources", [])
    if not sources:
        return Response("No sources configured\n", status=500)

    requested_tags = requested_source_tags(request.args)
    if requested_tags:
        sources = [
            source for source in sources
            if requested_tags & {str(tag).lower() for tag in source.get("tags", []) or []}
        ]
        if not sources:
            abort(404)

    all_links = []
    failed_sources = []
    query_args = request.args.copy()

    with ThreadPoolExecutor(max_workers=len(sources)) as pool:
        futures = [pool.submit(process_source, source, query_args) for source in sources]

    for source, future in zip(sources, futures):
        source_name = source.get("name", "unknown source")
        try:
            all_links.extend(future.result())
        except Exception as e:
            failed_sources.append(source_name)
            print(f"[{item.get('name', token)}] source {source_name} failed: {e}", file=sys.stderr, flush=True)

    if failed_sources and len(failed_sources) == len(sources):
        return Response(
            "All sources failed: " + ", ".join(failed_sources) + "\n",
            status=502,
        )

    output = item.get("output", {}) or {}
    dedupe_enabled = output.get("dedupe", True)
    output_format = output.get("format", "base64")

    if dedupe_enabled:
        all_links = dedupe_links(all_links)

    try:
        all_links = apply_parting_and_limit(all_links, output)
    except ValueError as e:
        return Response(f"{e}\n", status=400)

    if not all_links:
        return Response("No links produced\n", status=502)

    merged = "\n".join(all_links) + "\n"

    if output_format == "plain":
        return Response(merged, headers=response_headers())

    if output_format == "base64":
        return Response(encode_base64(merged), headers=response_headers())

    return Response(f"Unknown output format: {output_format}\n", status=500)

