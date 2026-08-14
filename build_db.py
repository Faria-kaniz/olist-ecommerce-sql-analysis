"""
Build olist.db from the raw Olist CSVs.

This is the actual cleaning step for this project: it reads each source
CSV, applies the fixes described in data_cleaning_notes.md, and loads the
corrected rows into a SQLite database defined by schema.sql. Run this
whenever the source CSVs change; it fully rebuilds olist.db from scratch.

Usage:
    python build_db.py

Expects the 8 source CSVs in data/ (alongside this script) and schema.sql
in the same folder as this script.

Data: Brazilian E-Commerce Public Dataset by Olist (Kaggle), licensed
CC BY-NC-SA 4.0 — see README.md "Data source & license" for attribution.
"""
import csv
import sqlite3
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parent
DATA_DIR = PROJECT_DIR / "data"
DB_PATH = PROJECT_DIR / "olist.db"
SCHEMA_PATH = PROJECT_DIR / "schema.sql"

# Category names that appear in products.csv but are missing an English
# translation in the official file — added here so the FK from products to
# product_category_translation has zero orphans instead of silently
# allowing untranslated categories through. See data_cleaning_notes.md #3.
MISSING_TRANSLATIONS = {
    "pc_gamer": "gaming_pc",
    "portateis_cozinha_e_preparadores_de_alimentos": "kitchen_portable_appliances",
}


def read_csv(filename):
    with open(DATA_DIR / filename, encoding="utf-8-sig", newline="") as fh:
        return list(csv.DictReader(fh))


def zero_pad_zip(value):
    """Zero-pad a zip-code-prefix string to 5 characters.

    Roughly a quarter of zip prefixes in this dataset start with '0'
    (common in Sao Paulo). Loaded as text on purpose — see
    data_cleaning_notes.md #5 for why a numeric type would corrupt them.
    """
    return value.strip().zfill(5)


def to_int_or_none(value):
    return int(value) if value not in (None, "") else None


def to_float_or_none(value):
    return float(value) if value not in (None, "") else None


def load_product_category_translation(con):
    rows = read_csv("product_category_name_translation.csv")
    data = [(r["product_category_name"], r["product_category_name_english"])
            for r in rows]
    data += list(MISSING_TRANSLATIONS.items())
    con.executemany(
        "INSERT INTO product_category_translation VALUES (?, ?)", data)
    print(f"product_category_translation: {len(data)} rows "
          f"({len(rows)} from file + {len(MISSING_TRANSLATIONS)} added)")


def load_sellers(con):
    rows = read_csv("olist_sellers_dataset.csv")
    data = [(r["seller_id"], zero_pad_zip(r["seller_zip_code_prefix"]),
              r["seller_city"], r["seller_state"]) for r in rows]
    con.executemany("INSERT INTO sellers VALUES (?, ?, ?, ?)", data)
    print(f"sellers: {len(data)} rows")


def load_customers(con):
    rows = read_csv("olist_customers_dataset.csv")
    data = [(r["customer_id"], r["customer_unique_id"],
              zero_pad_zip(r["customer_zip_code_prefix"]),
              r["customer_city"], r["customer_state"]) for r in rows]
    con.executemany("INSERT INTO customers VALUES (?, ?, ?, ?, ?)", data)
    print(f"customers: {len(data)} rows")


def load_products(con):
    rows = read_csv("olist_products_dataset.csv")
    data = [(
        r["product_id"],
        r["product_category_name"] or None,   # 610 products ship uncategorized
        to_int_or_none(r["product_name_lenght"]),
        to_int_or_none(r["product_description_lenght"]),
        to_int_or_none(r["product_photos_qty"]),
        to_float_or_none(r["product_weight_g"]),
        to_float_or_none(r["product_length_cm"]),
        to_float_or_none(r["product_height_cm"]),
        to_float_or_none(r["product_width_cm"]),
    ) for r in rows]
    con.executemany(
        "INSERT INTO products VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", data)
    print(f"products: {len(data)} rows")


def load_orders(con):
    rows = read_csv("olist_orders_dataset.csv")
    data = [(
        r["order_id"], r["customer_id"], r["order_status"],
        r["order_purchase_timestamp"],
        r["order_approved_at"] or None,
        r["order_delivered_carrier_date"] or None,
        r["order_delivered_customer_date"] or None,
        r["order_estimated_delivery_date"],
    ) for r in rows]
    con.executemany(
        "INSERT INTO orders VALUES (?, ?, ?, ?, ?, ?, ?, ?)", data)
    print(f"orders: {len(data)} rows")


def load_order_items(con):
    rows = read_csv("olist_order_items_dataset.csv")
    data = [(
        r["order_id"], int(r["order_item_id"]), r["product_id"],
        r["seller_id"], r["shipping_limit_date"],
        float(r["price"]), float(r["freight_value"]),
    ) for r in rows]
    con.executemany(
        "INSERT INTO order_items VALUES (?, ?, ?, ?, ?, ?, ?)", data)
    print(f"order_items: {len(data)} rows")


def load_order_payments(con):
    rows = read_csv("olist_order_payments_dataset.csv")
    data = [(
        r["order_id"], int(r["payment_sequential"]), r["payment_type"],
        int(r["payment_installments"]), float(r["payment_value"]),
    ) for r in rows]
    con.executemany(
        "INSERT INTO order_payments VALUES (?, ?, ?, ?, ?)", data)
    print(f"order_payments: {len(data)} rows")


def load_order_reviews(con):
    # (review_id, order_id) is the natural composite key here — review_id
    # alone repeats across different orders. See data_cleaning_notes.md #2.
    rows = read_csv("olist_order_reviews_dataset.csv")
    data = [(
        r["review_id"], r["order_id"], int(r["review_score"]),
        r["review_comment_title"] or None,
        r["review_comment_message"] or None,
        r["review_creation_date"], r["review_answer_timestamp"],
    ) for r in rows]
    con.executemany(
        "INSERT INTO order_reviews VALUES (?, ?, ?, ?, ?, ?, ?)", data)
    print(f"order_reviews: {len(data)} rows")


def main():
    if DB_PATH.exists():
        DB_PATH.unlink()

    con = sqlite3.connect(DB_PATH)
    con.execute("PRAGMA foreign_keys = ON;")
    con.executescript(SCHEMA_PATH.read_text(encoding="utf-8"))

    # Parents before children, so FK enforcement can stay on throughout.
    load_product_category_translation(con)
    load_sellers(con)
    load_customers(con)
    load_products(con)
    load_orders(con)
    load_order_items(con)
    load_order_payments(con)
    load_order_reviews(con)

    con.commit()

    violations = con.execute("PRAGMA foreign_key_check;").fetchall()
    print(f"\nPRAGMA foreign_key_check violations: {len(violations)}")
    if violations:
        for v in violations[:20]:
            print("  ", v)

    print("\nTable row counts:")
    for (name,) in con.execute(
            "SELECT name FROM sqlite_master WHERE type='table' "
            "ORDER BY name;"):
        (count,) = con.execute(f"SELECT COUNT(*) FROM {name}").fetchone()
        print(f"  {name:35s} {count:>8,}")

    con.close()
    print(f"\nDone -> {DB_PATH}")


if __name__ == "__main__":
    main()
