# T6-A1 — POS fast input

Baseline auxiliary 460f940a9b6b70dfc16d3cac1e32697f4e4c820d; shared tree 28b3e832a4f12194647444d2527f8e24d163141d. No legacy retail port (MASTER_PLAN section 1: new POS).

- P1 / retail_pos_workspace.dart baseline 678–731: scan submissions share search request version; a later scan supersedes an earlier lookup, and a late result clears next input. CONSOLIDATE: independent ordered scan queue, scope fencing, immediate buffer clear, ambiguous result requires choice.
- P1 / 649–695: one request per quantity tap. KEEP server quote; invalidate signatures synchronously and coalesce rapid edits (120ms).
- P1 / 184–230, 333–415, 844–934: scope restoration and checkout preparation must not allow stale cart editing. CONSOLIDATE guards; verify generation and cart stamp before saving pending command, block edits during pending. Keep canonical POS checkout, recovery, server ledger and idempotency.
- KEEP existing responsive product grid, photos, mobile layout and exact Decimal.
- Regression in retail_m2_test.dart: delayed first scan and second Enter, two counted, no payment while pending; rapid edits produce a single new quote; old quote cannot authorize checkout. Existing device widths, product images and payment tests remain.
- MISSING / next T6-A work: multiple durable carts with stable IDs, per-cart customer/price context, CAS ownership, migration of single draft, bind checkout intent to exact cart and reconcile crash after ACK. Also keyboard shortcuts, stock/price before add, customer/catalog pagination. Do not duplicate payment or pricing engines. Multi-cart not implemented in this slice.

No backend, migration or preview. No production release until CI/Codex exact head, merge authorization and previous OTA gate. T5-D v12: owner reports checking Android and requested next plan; backend exact release SHA and ready from Codespaces. This is not independent device UAT nor evidence of global OTA.
