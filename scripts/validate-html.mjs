import { readFileSync } from "node:fs";
const html = readFileSync(new URL("../index.html", import.meta.url), "utf8");
const scripts = [...html.matchAll(/<script(?:\\s[^>]*)?>([\\s\\S]*?)<\\/script>/gi)]
  .map((m) => m[1]).filter((s) => s.trim());
if (!scripts.length) throw new Error("No inline application script found");
for (const source of scripts) new Function(source);
for (const required of ["create_merchant_sale", "receive_merchant_purchase", "merchant_members", "merchant_products", "SOULA POS DZ"]) {
  if (!html.includes(required)) throw new Error("Missing expected application feature: " + required);
}
if (/service[_-]?role|sb_secret_/i.test(html)) throw new Error("A privileged Supabase key must never be shipped to the browser");
console.log("SOULA POS HTML/JavaScript validation passed");
