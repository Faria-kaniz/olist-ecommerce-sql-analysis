# Olist Brazilian E-Commerce — SQL Analysis

![SQL](https://img.shields.io/badge/SQL-SQLite-003B57?logo=sqlite&logoColor=white)
![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)
![Queries](https://img.shields.io/badge/business%20queries-14-informational)
![FK violations](https://img.shields.io/badge/FK%20violations-0-brightgreen)

A SQL portfolio project built on the public [Olist Brazilian E-Commerce
dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce):
~100K orders placed on a Brazilian multi-vendor marketplace between
September 2016 and October 2018, across orders, order items, payments,
reviews, customers, sellers, and products.

The focus of this project isn't just "write some SQL" — it's the full
small-scale analyst workflow: profile the raw data for real problems,
design a schema around what was actually found, build it with foreign
keys enforced end to end, then answer concrete business questions and
verify every number before writing it down.

---

## Entity-relationship diagram

```mermaid
erDiagram
    PRODUCT_CATEGORY_TRANSLATION ||--o{ PRODUCTS : categorizes
    CUSTOMERS ||--o{ ORDERS : places
    SELLERS ||--o{ ORDER_ITEMS : ships
    PRODUCTS ||--o{ ORDER_ITEMS : "sold as"
    ORDERS ||--o{ ORDER_ITEMS : contains
    ORDERS ||--o{ ORDER_PAYMENTS : "paid via"
    ORDERS ||--o{ ORDER_REVIEWS : receives

    CUSTOMERS {
        text customer_id PK
        text customer_unique_id "real recurring shopper"
        text customer_zip_code_prefix
        text customer_city
        text customer_state
    }
    ORDERS {
        text order_id PK
        text customer_id
        text order_status
        text order_purchase_timestamp
        text order_delivered_customer_date
        text order_estimated_delivery_date
    }
    ORDER_ITEMS {
        text order_id PK
        int order_item_id PK
        text product_id
        text seller_id
        real price
        real freight_value
    }
    ORDER_PAYMENTS {
        text order_id PK
        int payment_sequential PK
        text payment_type
        int payment_installments
        real payment_value
    }
    ORDER_REVIEWS {
        text review_id PK
        text order_id PK
        int review_score
    }
    PRODUCTS {
        text product_id PK
        text product_category_name "nullable"
        real product_weight_g
    }
    SELLERS {
        text seller_id PK
        text seller_city
        text seller_state
    }
    PRODUCT_CATEGORY_TRANSLATION {
        text product_category_name PK
        text product_category_name_english
    }
```

`order_items`, `order_payments`, and `order_reviews` all use a **composite
primary key** rather than a single surrogate ID — see [Approach](#approach)
below for why (short version: the obvious single-column key doesn't hold up
under a duplicate check).

---

## What's in this repo

| File | What it is |
|---|---|
| `data/` | The 8 source CSVs (~62 MB total) — see [Data source & license](#data-source--license) |
| `schema.sql` | The DDL that defines all 8 tables, with design decisions commented inline |
| `build_db.py` | The cleaning/load script — reads `data/*.csv`, applies the fixes below, builds `olist.db` |
| `queries.sql` | 14 commented SQL queries, each answering one business question |
| `data_cleaning_notes.md` | Every data quality check run, what was found, what was (and wasn't) fixed |
| `screenshots/` | DB Browser for SQLite running a query against `olist.db` |
| `README.md` | This file |
| `olist.db` | *Not committed* — generated locally, see Quickstart (127 MB, over GitHub's 100 MB file limit) |

---

## Quickstart

```bash
git clone <this-repo-url>
cd olist_ecommerce_sql
```

1. Build the database — pure standard library, no `pip install` needed:
   ```bash
   python build_db.py
   ```
   Reads the CSVs already included in `data/`. Prints row counts per table
   and the result of `PRAGMA foreign_key_check` (should read
   **0 violations**).
2. Explore it with [DB Browser for SQLite](https://sqlitebrowser.org)
   (free) — open `olist.db`, then **File → Open SQL file…** and pick
   `queries.sql`, or with the Python standard library directly:
   ```python
   import sqlite3
   con = sqlite3.connect("olist.db")
   for row in con.execute("SELECT * FROM orders LIMIT 5"):
       print(row)
   ```

---

## Screenshot

`queries.sql` loaded and run against `olist.db` in DB Browser for SQLite —
Q14 (top categories by average order value):

![Query Q14 running in DB Browser for SQLite, showing category, orders, and avg_order_value columns with computers at the top](screenshots/execute_sql_query_result.png)

---

## Approach

1. **Investigate before modeling.** Before writing a single `CREATE TABLE`,
   every CSV was scanned in full (not sampled) for nulls, duplicate keys,
   orphaned foreign keys, and date-logic inconsistencies. That investigation
   is written up in `data_cleaning_notes.md` — it surfaces two things that
   would otherwise quietly break downstream analysis: `customer_id` is a
   per-order identifier rather than a persistent shopper ID (the real
   customer is `customer_unique_id`), and zip-code prefixes need to be
   stored as text, not integers, or ~24,000 of them silently lose a leading
   zero.
2. **Design the schema around what the checks found**, not around the raw
   CSV columns as-is: composite keys where a single column wasn't reliably
   unique (`order_reviews`), a corrected category-translation table (2
   categories were missing English names), renamed columns where the source
   had typos, and foreign keys enforced with `PRAGMA foreign_keys = ON` —
   confirmed via `PRAGMA foreign_key_check` returning **zero violations**
   after load.
3. **Write business questions, not just "SELECT everything."** Each query
   in `queries.sql` is commented with the specific question it answers, and
   the file opens with the modeling conventions used throughout (how
   "revenue" is defined, which order statuses count, why repeat-customer
   analysis groups by `customer_unique_id`) so the logic is auditable rather
   than implicit.
4. **Verify every number before writing it down.** Every figure in the
   Key Findings section below was pulled directly from running the queries
   in `queries.sql` against the finished `olist.db` — nothing here is
   estimated or written from memory of the source data.

**Modeling choices worth knowing before you read the queries:**
- "Revenue" = `SUM(price + freight_value)` from `order_items`, restricted to
  `order_status = 'delivered'` (97% of all orders) — i.e. recognized revenue
  from completed sales, not gross bookings including canceled orders.
- Repeat-customer analysis groups by `customer_unique_id`, never
  `customer_id` (see `data_cleaning_notes.md`, finding #1).

---

## Key Findings

**1. Late delivery is the single biggest driver of bad reviews — and it's rare.**
Orders arrive in 12.6 days on average against a promised window of 23.7 days
(Olist under-promises by design, delivering ~11 days early on average), and
only 8.1% of orders arrive late. But for that 8.1%, the effect on
satisfaction is severe: average review score drops from 4.29 (on-time) to
2.57 (late), and the share of 1–2 star reviews jumps from 9.2% to 54%. Delivery
reliability protects review scores more than any other single lever in this
data.

**2. Revenue is on a clear growth trajectory.** After a small 2016 pilot
period (267 orders, $46.7K — most of the second half of 2016 barely
registers), full-year 2017 closed at $6.92M and 2018 reached $8.45M *before
the extract cuts off in mid-October* — 2018 was already ahead of all of 2017
with two and a half months of data missing. November 2017 was the single
biggest month on record ($1.15M), consistent with a Black Friday effect.

**3. Revenue is concentrated, but not dangerously so.** The top 5 categories
by revenue (health & beauty, watches & gifts, bed/bath/table, sports &
leisure, computer accessories) account for ~39% of all delivered revenue —
meaningful concentration, but no single category is a single point of
failure the way it would be in a narrower catalog.

**4. Repeat customers are rare, but disproportionately valuable.** Only
3.0% of distinct customers (by `customer_unique_id`) placed more than one
order, yet that 3.0% generated 5.6% of total revenue — almost double their
population share. Retention is a real, under-exploited lever here: this
marketplace is overwhelmingly acquisition-driven today, and even a modest
lift in repeat-purchase rate would move revenue disproportionately.

**5. Where you ship matters more than what you sell for order economics.**
São Paulo drives 42% of all delivered orders but has the *lowest* average
order value of any major state ($142), while more distant states — Pará
($224), Ceará ($208), Maranhão ($206) — post notably higher AOVs. Freight is
the likely driver: some categories carry freight costs equal to 25–54% of
the item price (see Q13 in `queries.sql`), and that cost scales with
shipping distance, inflating order totals for customers farther from the
São Paulo–centered seller base.

*Caveat on finding #1:* delivery lateness explains some, but not all, of
the review-score picture. `office_furniture` and `audio` are both
top-6 for late-delivery rate *and* bottom-10 for review score, supporting
the link — but high-volume categories like `bed_bath_table` and
`furniture_decor` score just as low (3.92 / 3.95) with only average
lateness rates (~10%), pointing to a separate quality- or
expectation-mismatch issue in those categories that delivery time alone
doesn't explain (see Q10/Q11 in `queries.sql`).

---

## The 14 business questions answered in `queries.sql`

1. Monthly revenue trend and month-over-month growth rate
2. Top-selling product categories by revenue and by order count
3. Overall average order value (AOV)
4. Average order value by customer state
5. Delivery time analysis — actual vs. estimated, on-time rate
6. Review score by on-time vs. late delivery
7. Repeat customer rate and revenue contribution from repeat customers
8. Top 10 sellers by revenue
9. Payment method breakdown (share of orders, share of revenue, avg installments)
10. Product categories with the worst average review scores
11. Late-delivery rate by product category (explains *why* some categories score worst)
12. Annual revenue and order count
13. Freight cost as a share of item price, by category
14. Top categories by average order value (ticket size, not total revenue)

A representative example (Q6 — does a late delivery actually hurt the review score?):

```sql
SELECT
    CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date
         THEN 'late' ELSE 'on_time' END              AS delivery_outcome,
    COUNT(*)                                          AS reviewed_orders,
    ROUND(AVG(r.review_score), 2)                     AS avg_review_score,
    ROUND(100.0 * SUM(CASE WHEN r.review_score <= 2 THEN 1 ELSE 0 END)
          / COUNT(*), 1)                              AS pct_1_or_2_star
FROM orders o
JOIN order_reviews r ON r.order_id = o.order_id
WHERE o.order_status = 'delivered'
  AND o.order_delivered_customer_date IS NOT NULL
GROUP BY 1;
```

The full set, with every query commented against the question it answers,
is in [`queries.sql`](queries.sql).

---

## Data quality — highlights

Full details, numbers, and the fix-or-not reasoning for each are in
[`data_cleaning_notes.md`](data_cleaning_notes.md). The two most consequential
findings:

- **`customer_id` is not a persistent customer.** It's minted per checkout
  session — 2,997 real people (by `customer_unique_id`) placed orders under
  more than one `customer_id`. Any repeat-purchase analysis that groups by
  `customer_id` instead will understate the repeat rate.
- **`review_id` is not a valid single-column key.** 814 duplicate values,
  because the same review can legitimately link to more than one order. The
  composite `(review_id, order_id)` pair is unique and is used as the
  primary key in `schema.sql`.

Every foreign key relationship was verified with `PRAGMA foreign_key_check`
after the full load — **0 violations** across all 8 tables.

---

## Data source & license

Data: [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)
on Kaggle, by Olist Store, licensed
[**CC BY-NC-SA 4.0**](https://creativecommons.org/licenses/by-nc-sa/4.0/)
(Attribution — NonCommercial — ShareAlike). The 8 CSVs in `data/` are
included in this repo under that license: this project is a non-commercial
portfolio/educational use, credit is given here to Olist as the original
publisher, and any reuse of this repo's data should carry the same license
forward. `olist_geolocation_dataset.csv` is part of the original Kaggle
release but isn't used by this project and isn't included here.

All analysis, SQL, and code in this repo (everything outside `data/`) is
original work by the repo author.
