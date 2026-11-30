"""Check the Olist CSV files and load them into MySQL (database: olist).

Setup:  pip install pandas sqlalchemy mysql-connector-python
Run:    python load_olist.py     (run from the project folder)
"""
from getpass import getpass
from pathlib import Path

import pandas as pd
from sqlalchemy import String, create_engine, text
from sqlalchemy.engine import URL

RAW = Path("data/raw")
# table: (file name, columns that should be unique together)
TABLES = {
    "customers": ("olist_customers_dataset.csv", ["customer_id"]),
    "orders": ("olist_orders_dataset.csv", ["order_id"]),
    "order_items": ("olist_order_items_dataset.csv", ["order_id", "order_item_id"]),
    "payments": ("olist_order_payments_dataset.csv", ["order_id", "payment_sequential"]),
    "reviews": ("olist_order_reviews_dataset.csv", ["review_id", "order_id"]),
    "products": ("olist_products_dataset.csv", ["product_id"]),
    "sellers": ("olist_sellers_dataset.csv", ["seller_id"]),
    "category_translation": ("product_category_name_translation.csv", ["product_category_name"]),
}
DATE_COLUMNS = {
    "order_purchase_timestamp", "order_approved_at", "order_delivered_carrier_date",
    "order_delivered_customer_date", "order_estimated_delivery_date",
    "shipping_limit_date", "review_creation_date", "review_answer_timestamp",
}


def read_table(file_name):
    path = RAW / file_name
    header = pd.read_csv(path, nrows=0, encoding="utf-8-sig").columns
    # keep IDs and zip codes as text so leading zeros are not lost
    as_text = {c: str for c in header if c.endswith("_id") and c != "order_item_id"}
    as_text.update({c: str for c in header if c.endswith("zip_code_prefix")})
    df = pd.read_csv(path, dtype=as_text, encoding="utf-8-sig")
    for column in DATE_COLUMNS.intersection(df.columns):
        df[column] = pd.to_datetime(df[column], errors="coerce")
    return df


def main():
    missing = [f for f, _ in TABLES.values() if not (RAW / f).exists()]
    if missing:
        raise SystemExit("Missing files in data/raw:\n" + "\n".join(missing))

    password = getpass("MySQL password: ")
    settings = dict(drivername="mysql+mysqlconnector", username="root",
                    password=password, host="localhost", query={"charset": "utf8mb4"})
    with create_engine(URL.create(**settings)).begin() as conn:
        conn.execute(text("CREATE DATABASE IF NOT EXISTS olist CHARACTER SET utf8mb4"))
    engine = create_engine(URL.create(database="olist", **settings))

    report = []
    for table, (file_name, key) in TABLES.items():
        df = read_table(file_name)
        duplicates = int(df.duplicated(subset=key).sum())
        report.append({"table": table, "rows": len(df), "duplicate_keys": duplicates,
                       "missing_values": int(df.isna().sum().sum())})
        types = {c: String(64) for c in df.columns if c.endswith("_id") and c != "order_item_id"}
        df.to_sql(table, engine, if_exists="replace", index=False, dtype=types, chunksize=2000)
        with engine.begin() as conn:
            for column in types:
                conn.execute(text(f"CREATE INDEX idx_{table}_{column} ON {table} ({column})"))
        print(f"Loaded {table}: {len(df):,} rows", flush=True)

    summary = pd.DataFrame(report)
    summary.to_csv("data_quality_report.csv", index=False)
    print("\n" + summary.to_string(index=False))


if __name__ == "__main__":
    main()
