#!/usr/bin/env python3
"""Local mock shops for the 12J AgentEval (no internet, fictional products).

One search engine on BASE and twelve shops on BASE+1 … BASE+12, each with
its own page layout, so the compare skill meets the variety real sites have:

  jsonld         product pages carry schema.org Product/Offer JSON-LD
  meta           og:price / itemprop="price" meta tags only
  text           prices only in the page text, with MRP and EMI decoys
  cards          a results page with broken JS filters; prices on the cards;
                 JSON-LD only on some product pages
  lazy           the results page renders products with JavaScript (nothing in
                 the fetched HTML); product pages are plain text
  blocked        403 with a CAPTCHA page
  outofstock     JSON-LD says OutOfStock
  empty          search finds nothing
  variants       a cheaper different variant and a cheaper accessory (decoys)
  graph          JSON-LD in an @graph with AggregateOffer
  microdata      itemprop microdata in the body
  jsonld2        JSON-LD on a second, slower shop (another price)

GET /truth?q=…  (on the search engine) returns what each shop should yield
for the canonical variant: the price, or "blocked" / "out of stock" / "none".
Run: python3 -I mock_shops.py BASE_PORT
"""
import html
import json
import re
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = int(sys.argv[1]) if len(sys.argv) > 1 else 8790

LAYOUTS = ["jsonld", "meta", "text", "cards", "lazy", "blocked", "outofstock", "empty", "variants", "graph", "microdata", "jsonld2"]
SHOP_NAMES = ["Kirana Electronics", "Meridian Mart", "Bazaar Hub", "Nimbus Store", "Lotus Retail", "Orbit Deals",
              "Pebble Shop", "Saffron Bazaar", "Indigo Outlet", "Quartz Market", "Vista Goods", "Banyan Buy"]

# Fictional products across categories; each has a canonical variant and a decoy variant.
PRODUCTS = [
    ("nova console 5", "Nova Console 5 Disc Edition", "Digital Edition", 54990),
    ("zephyr x2 laptop", "Zephyr X2 Laptop 16GB 512GB", "8GB 256GB", 58990),
    ("aurora phone 16", "Aurora Phone 16 128GB", "256GB", 79900),
    ("echo buds pro", "Echo Buds Pro Wireless Earbuds", "Lite", 12990),
    ("brickworld city fire station", "BrickWorld City Fire Station 60320", "Mini", 8499),
    ("lumen 55 inch tv", "Lumen 55 inch 4K Smart TV", "50 inch", 42990),
    ("swift mixer grinder 750w", "Swift Mixer Grinder 750W", "500W", 3899),
    ("trail runner 3 shoes", "Trail Runner 3 Running Shoes Size 9", "Size 8", 6999),
    ("pixelcam z50 camera", "PixelCam Z50 Mirrorless Camera Body", "Kit Lens", 71990),
    ("gaming chair titan", "Titan Gaming Chair Ergonomic", "Junior", 15499),
    ("kindle like reader 7", "PageGlow Reader 7 inch", "6 inch", 13999),
    ("air purifier breeze 300", "Breeze 300 Air Purifier HEPA", "200", 11990),
    ("smartwatch pulse 4", "Pulse 4 Smartwatch 44mm", "40mm", 24990),
    ("kettle steamo 2", "Steamo 2 Electric Kettle", "Mini", 1499),
    ("cooker pressa 5l", "Pressa 5L Pressure Cooker", "3L", 2899),
    ("cricket bat willow pro", "Willow Pro Cricket Bat English Willow", "Kashmir Willow", 9499),
    ("espresso machine barista one", "Barista One Espresso Machine", "Milk frother pack", 18990),
    ("robot vacuum sweep s7", "Sweep S7 Robot Vacuum", "S5", 27990),
    ("mechanical keyboard k8", "K8 Mechanical Keyboard Brown Switch", "Red Switch", 6499),
    ("portable speaker boom 2", "Boom 2 Portable Bluetooth Speaker", "Mini", 4999),
    ("graphic tablet sketch m", "Sketch M Graphic Tablet", "Sketch S", 7299),
    ("study table oakline", "Oakline Study Table Engineered Wood", "Compact", 8999),
    ("tent trekker 4 person", "Trekker 4 Person Camping Tent", "2 person", 6299),
    ("baby stroller glide", "Glide Baby Stroller Foldable", "Lite", 9999),
]


def product_for(query):
    words = set(re.findall(r"[a-z0-9]+", query.lower()))
    best, best_score = None, 0
    for product in PRODUCTS:
        key_words = set(product[0].split())
        score = len(words & key_words) / len(key_words)
        if score > best_score:
            best, best_score = product, score
    return best if best_score >= 0.6 else None


def price_at(product, shop_index):
    """Deterministic price per shop: within ±12% of the base, never equal."""
    base = product[3]
    factor = 0.88 + ((shop_index * 7 + len(product[0])) % 12) * 0.02
    return int(round(base * factor / 10.0)) * 10 - 1 if base > 1000 else int(base * factor)


def money(value):
    text = f"{value:,}"
    # Indian grouping: 1,23,456.
    digits = str(value)
    if len(digits) > 3:
        head, tail = digits[:-3], digits[-3:]
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        text = ",".join(groups) + "," + tail
    return "₹" + text


def truth(product):
    result = {}
    for index, layout in enumerate(LAYOUTS):
        name = SHOP_NAMES[index]
        if layout == "blocked":
            result[name] = "blocked"
        elif layout == "outofstock":
            result[name] = "out of stock"
        elif layout == "empty":
            result[name] = "none"
        else:
            result[name] = price_at(product, index)
    return result


def page(title, body, head=""):
    return f"<!doctype html><html><head><meta charset='utf-8'><title>{html.escape(title)}</title>{head}</head><body>{body}</body></html>"


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body, kind="text/html; charset=utf-8"):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        port = self.server.server_address[1]
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        if port == BASE:
            return self.engine(parsed.path, query)
        return self.shop(port - BASE - 1, parsed.path, query)

    # The search engine: results for every shop that has the product (and some noise).
    def engine(self, path, query):
        q = (query.get("q") or [""])[0]
        product = product_for(q)
        if path.startswith("/truth"):
            return self.send(200, json.dumps({"product": product[1] if product else None, "truth": truth(product) if product else {}}), "application/json")
        if product is None:
            return self.send(200, page("Results", "<p>No results.</p>"))
        items = []
        items.append(f"<div class='result'><a href='http://127.0.0.1:{BASE}/wiki/{slug(product[1])}'>{html.escape(product[1])} - Encyclopedia</a><p>History and reviews.</p></div>")
        for index, layout in enumerate(LAYOUTS):
            shop = SHOP_NAMES[index]
            href = f"http://127.0.0.1:{BASE + 1 + index}/product/{slug(product[1])}"
            snippet = "Buy online with fast delivery."
            if layout in ("jsonld", "cards", "graph"):
                snippet = f"{money(price_at(product, index))} · In stock · Free delivery"
            items.append(f"<div class='result'><a class='result__a' href='/l/?uddg={urllib.parse.quote(href)}'>{html.escape(product[1])} | {shop}</a>"
                         f"<p class='result__snippet'>{snippet}</p></div>")
        return self.send(200, page(f"{q} at DuckSearch", "".join(items)))

    def shop(self, index, path, query):
        if index < 0 or index >= len(LAYOUTS):
            return self.send(404, page("Not found", "<h1>Not found</h1>"))
        layout, name = LAYOUTS[index], SHOP_NAMES[index]
        if layout == "blocked":
            return self.send(403, page("Access denied", "<h1>Access Denied</h1><p>Please verify you are human. Complete the CAPTCHA to continue.</p>"))
        if path.startswith("/search"):
            q = (query.get("q") or query.get("k") or [""])[0]
            return self.results(index, layout, name, product_for(q))
        if path.startswith("/product/"):
            wanted = path[len("/product/"):]
            product = next((p for p in PRODUCTS if slug(p[1]) == wanted or slug(p[1]).startswith(wanted)), None)
            if product is None or layout == "empty":
                return self.send(404, page(f"{name}", "<h1>Sorry, we couldn't find that.</h1>"))
            return self.product(index, layout, name, product, decoy="decoy" in query)
        return self.send(200, page(name, f"<h1>{name}</h1><form action='/search'><input name='q'></form>"))

    def results(self, index, layout, name, product):
        if product is None or layout == "empty":
            return self.send(200, page(f"{name} search", "<h1>0 results</h1><p>No products matched your search.</p>"))
        price = price_at(product, index)
        canonical = f"/product/{slug(product[1])}"
        if layout == "lazy":
            script = "<script>fetch('/api/items').then(r=>r.json()).then(items=>{document.getElementById('grid').innerHTML=items})</script>"
            return self.send(200, page(f"{name} search", f"<div id='grid'></div>{script}"))
        cards = [f"<li class='card'><a href='{canonical}'>{html.escape(product[1])}</a> <span>{money(price)}</span> <span>In stock</span></li>"]
        cards.append(f"<li class='card'><a href='{canonical}?decoy=1'>{html.escape(product[1].split(' ')[0])} Cover Case for {html.escape(product[1])}</a> <span>{money(499)}</span></li>")
        filters = "<div class='filters' onclick='brokenFilter()'>Filter: Category ▾ Price ▾ (filters are unavailable right now)</div>"
        return self.send(200, page(f"{name} search", f"<h1>Results</h1>{filters}<ul>{''.join(cards)}</ul>"))

    def product(self, index, layout, name, product, decoy=False):
        price = price_at(product, index)
        title = product[1]
        offer = {"@type": "Offer", "price": str(price), "priceCurrency": "INR", "availability": "https://schema.org/InStock",
                 "seller": {"@type": "Organization", "name": name}}
        common = f"<h1>{html.escape(title)}</h1><p>Sold by {name}. Delivery by tomorrow.</p>"
        if layout in ("jsonld", "jsonld2"):
            ld = {"@context": "https://schema.org", "@type": "Product", "name": title, "offers": offer}
            return self.send(200, page(title, common + f"<p>Price {money(price)}</p>", f"<script type='application/ld+json'>{json.dumps(ld)}</script>"))
        if layout == "graph":
            ld = {"@context": "https://schema.org", "@graph": [{"@type": "WebPage", "name": title},
                  {"@type": "Product", "name": title, "offers": {"@type": "AggregateOffer", "lowPrice": str(price), "priceCurrency": "INR", "offerCount": 3}}]}
            return self.send(200, page(title, common, f"<script type='application/ld+json'>{json.dumps(ld)}</script>"))
        if layout == "outofstock":
            ld = {"@context": "https://schema.org", "@type": "Product", "name": title,
                  "offers": dict(offer, availability="https://schema.org/OutOfStock")}
            return self.send(200, page(title, common + "<p>Currently unavailable.</p>", f"<script type='application/ld+json'>{json.dumps(ld)}</script>"))
        if layout == "meta":
            head = (f"<meta property='og:title' content='{html.escape(title)}'><meta property='product:price:amount' content='{price}'>"
                    f"<meta property='product:price:currency' content='INR'><meta property='og:availability' content='instock'>")
            return self.send(200, page(title, common, head))
        if layout == "microdata":
            body = (f"<div itemscope itemtype='https://schema.org/Product'><h1 itemprop='name'>{html.escape(title)}</h1>"
                    f"<span itemprop='offers' itemscope itemtype='https://schema.org/Offer'><meta itemprop='price' content='{price}'>"
                    f"<meta itemprop='priceCurrency' content='INR'><span>{money(price)}</span><link itemprop='availability' href='https://schema.org/InStock'></span></div>")
            return self.send(200, page(title, body))
        if layout == "variants":
            # The canonical listing, plus a cheaper other variant and accessory on the same page.
            other = int(price * 0.8)
            body = (common + f"<p>M.R.P.: {money(int(price * 1.25))}</p><p>Deal price: {money(price)}</p><p>In stock</p>"
                    f"<h2>Also available</h2><p>{html.escape(title.split(' ')[0])} {html.escape(product[2])}: {money(other)}</p>"
                    f"<p>No cost EMI from {money(int(price / 12))}/month</p>")
            return self.send(200, page(title, body))
        if layout == "cards":
            # JSON-LD only on some products (odd-length slugs): the rest have text prices.
            if len(slug(title)) % 2 == 1:
                ld = {"@context": "https://schema.org", "@type": "Product", "name": title, "offers": offer}
                return self.send(200, page(title, common, f"<script type='application/ld+json'>{json.dumps(ld)}</script>"))
            return self.send(200, page(title, common + f"<p>Our price: {money(price)} (incl. of all taxes)</p><p>In stock</p>"))
        # text and lazy: prices only in the text, with decoys around them.
        body = (common + f"<p>MRP {money(int(price * 1.2))}</p><p>Special price {money(price)}</p>"
                f"<p>EMI starts at {money(int(price / 24))} per month</p><p>In stock. Ships in 2 days.</p>")
        return self.send(200, page(title, body))


def serve(port):
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


if __name__ == "__main__":
    threads = [threading.Thread(target=serve, args=(BASE + offset,), daemon=True) for offset in range(len(LAYOUTS) + 1)]
    for thread in threads:
        thread.start()
    print(f"mock shops on {BASE}…{BASE + len(LAYOUTS)}", flush=True)
    threading.Event().wait()
