# Data Cleaning Notes — Olist Brazilian E-Commerce

Source: 8 CSVs in `data/` (the original Kaggle release also includes a 9th
file, `olist_geolocation_dataset.csv`, which is out of scope for this
project — no query here needs zip-level lat/long, so it was not included).

This document records what was checked, what was found, and what was done
about it before `olist.db` was built. All figures below come from a full
scan of every row in every file (via pandas), not a sample.

## Method

Ran full null/duplicate/referential-integrity/date-range checks per table,
then cross-checked every foreign key relationship (customers ↔ orders ↔
order_items ↔ products/sellers, orders ↔ order_payments, orders ↔
order_reviews) before writing `schema.sql`. `olist.db` was then built with
`PRAGMA foreign_keys = ON`, and `PRAGMA foreign_key_check` was run
immediately after loading — **0 violations**, confirming the fixes below
actually closed the gaps rather than just describing them.

---

## Findings & fixes

### 1. `customer_id` is not a persistent customer — `customer_unique_id` is
This is the single most important gotcha in the dataset. Every row in
`customers` has a unique `customer_id` (99,441 rows, 0 duplicates), but
grouping by `customer_unique_id` collapses that to **96,096 distinct real
people** — 2,997 of whom placed orders under more than one `customer_id`.
Olist appears to mint a new `customer_id` per order/checkout session rather
than reusing one account ID.

**Fix:** kept both columns in the `customers` table (schema.sql), but every
query in `queries.sql` that touches repeat-purchase behavior groups by
`customer_unique_id`, never `customer_id`. Getting this wrong would make the
repeat-customer rate look far lower than it actually is (each repeat visit
would count as a "new" customer).

### 2. `order_reviews` has no usable single-column primary key
`review_id` alone has 814 duplicate values — but they are not corrupted
rows. On inspection, 789 distinct `review_id` values are each linked to
**two different `order_id` values**, and separately, 547 orders carry more
than one `review_id` (customers who left a follow-up review). Both are a
real quirk of how Olist links its post-purchase survey to orders, not bad
data — confirmed by checking `review_creation_date`/`review_answer_timestamp`
pairs, which are internally consistent per row.

**Fix:** verified the *pair* `(review_id, order_id)` has zero duplicates
across all 99,224 rows, and used that composite pair as the primary key in
`schema.sql` instead of `review_id` alone.

### 3. Two product categories were missing from the translation table
`products.product_category_name` uses 73 distinct category values, but
`product_category_name_translation.csv` only defines English names for 71
of them. Missing: `pc_gamer` and
`portateis_cozinha_e_preparadores_de_alimentos`.

**Fix:** added both to the translation table at load time (see
`MISSING_TRANSLATIONS` in the loader) so every category-name join resolves
to an English label with no `NULL`s:
- `pc_gamer` → `gaming_pc`
- `portateis_cozinha_e_preparadores_de_alimentos` → `kitchen_portable_appliances`

### 4. 610 products have no category at all
610 of 32,951 products (1.9%) have `NULL` for `product_category_name` (and,
correlated, also `NULL` for name length / description length / photo
count — these look like incomplete seller listings, not a random gap).

**Fix:** left as `NULL` — deleting or guessing a category would fabricate
data. `product_category_name` allows `NULL` in the schema, and category
queries either filter these out explicitly or group them under
"uncategorized," noted inline in `queries.sql`.

### 5. Zip code prefixes would lose leading zeros under a numeric type
23,995 of 99,441 customer rows (24%) have a `customer_zip_code_prefix`
starting with `0` (e.g. `01151`, `09790` — common in São Paulo). A naive
`INTEGER` column, or loading via a tool that auto-infers numeric types
(confirmed with pandas' default `read_csv`, which silently returns `1151`),
would corrupt roughly a quarter of all zip prefixes.

**Fix:** `customer_zip_code_prefix` and `seller_zip_code_prefix` are stored
as fixed-width `TEXT` (`zfill(5)` on load), matching their real nature as
identifiers, not quantities.

### 6. `payment_type` includes an undefined value
3 of 103,886 payment rows have `payment_type = 'not_defined'`, and all 3
also carry `payment_value = 0.00`. A further 6 rows have a normal
`payment_type` but `payment_value = 0.00` (9 total `<= 0` rows).

**Fix:** left as-is — 9 rows out of 103,886 (0.01%) is immaterial to any
revenue total, and zeroing/dropping them would understate order counts.
`queries.sql` notes where `payment_type = 'not_defined'` is excluded from
the payment-method breakdown so it doesn't appear as a misleading category
next to `credit_card` / `boleto` / etc.

### 7. Order-status / delivery-date inconsistencies (small, left as-is)
- 8 orders marked `delivered` have no `order_delivered_customer_date`.
- 14 orders marked `delivered` have no `order_approved_at`.
- 6 orders **not** marked `delivered` nevertheless have a
  `order_delivered_customer_date` populated (likely later canceled/returned
  after physical delivery).
- 0 orders have a delivery date earlier than their purchase timestamp (a
  sanity check that passed cleanly).

**Fix:** none applied — each case is a few dozen rows out of 99,441 (well
under 0.1%). Delivery-time queries in `queries.sql` filter to
`order_status = 'delivered' AND order_delivered_customer_date IS NOT NULL`,
which naturally excludes the ambiguous rows rather than guessing at them.

### 8. The date range includes a near-empty pilot period and a partial final month
`order_purchase_timestamp` spans 2016-09-04 to 2018-10-17, but:
- **Sep–Dec 2016** totals 329 orders across 4 months (vs. ~2,000–7,500/month
  from 2017 onward) — this reads as a pilot/soft-launch period, not missing
  data.
- **Sep–Oct 2018** totals only 20 orders — the extract simply stops
  mid-October 2018, so the last month is a partial month, not a real
  demand drop.

**Fix:** none applied to the data itself (both periods are genuine, not
corrupted), but the monthly revenue trend query and its interpretation in
`README.md` explicitly call out 2016 and the Sep–Oct 2018 tail as
partial/non-representative periods, so they aren't misread as a launch
spike or an end-of-life collapse.

### 9. Column name typos carried over from the source files
The products file ships `product_name_lenght` and
`product_description_lenght` (misspelled). **Fix:** renamed to
`product_name_length` / `product_description_length` in `schema.sql` — the
data is unchanged, only the column name.

---

## Checks that passed cleanly (no fix needed)

- No duplicate `order_id`, `customer_id`, `product_id`, or `seller_id`.
- No duplicate `(order_id, order_item_id)` pairs in `order_items`.
- No duplicate `(order_id, payment_sequential)` pairs in `order_payments`.
- No negative or zero `price` in `order_items`; no negative `freight_value`.
- No negative `payment_installments`.
- Every `orders.customer_id`, `order_items.order_id/product_id/seller_id`,
  `order_payments.order_id`, and `order_reviews.order_id` resolves to a
  real parent row — 0 orphans in every FK direction, both before the fixes
  above (for the FKs those fixes didn't touch) and confirmed again via
  `PRAGMA foreign_key_check` after loading `olist.db`.
- No stray whitespace/casing inconsistencies in `product_category_name`.

## Known, intentional gaps (not bugs)

- 775 orders have no `order_items` row (mostly canceled/unavailable orders
  that never reached a line-item stage).
- 1 order has no `order_payments` row.
- 768 orders have no `order_reviews` row (review is optional / not yet
  submitted).

These are left as natural `LEFT JOIN` gaps rather than treated as errors —
an order that was canceled before shipping is not expected to have a
review.
