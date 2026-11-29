"""Download the UCI "Online Retail II" dataset and convert it to one CSV file that MySQL can load.

Run from the project folder:  python src/prepare_data.py
Source: https://archive.ics.uci.edu/dataset/502/online+retail+ii (licence: CC BY 4.0)

The Excel file has two sheets (December 2009 - December 2010, and December 2010 - December 2011).
Python is only used here to turn Excel into CSV; all cleaning happens in SQL (sql/03_transform.sql).
"""
import io
import urllib.request
import zipfile
from pathlib import Path

import pandas as pd

URL = "https://archive.ics.uci.edu/static/public/502/online+retail+ii.zip"
ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data" / "raw"
XLSX = RAW / "online_retail_II.xlsx"
CSV = RAW / "online_retail_ii.csv"


def download() -> None:
    if XLSX.exists():
        return
    RAW.mkdir(parents=True, exist_ok=True)
    print("Downloading from UCI Machine Learning Repository (about 45 MB) ...")
    with urllib.request.urlopen(URL) as response:
        archive = zipfile.ZipFile(io.BytesIO(response.read()))
    XLSX.write_bytes(archive.read("online_retail_II.xlsx"))


def to_csv() -> None:
    print("Reading both Excel sheets (this takes a few minutes) ...")
    sheets = pd.read_excel(XLSX, sheet_name=None, dtype={"Invoice": str, "StockCode": str})
    df = pd.concat(sheets.values(), ignore_index=True)
    df["Customer ID"] = df["Customer ID"].astype("Int64")          # 13085.0 -> 13085, blanks stay empty
    df["Description"] = df["Description"].str.strip()
    df["InvoiceDate"] = df["InvoiceDate"].dt.strftime("%Y-%m-%d %H:%M:%S")
    # "\N" is how MySQL's LOAD DATA reads a missing value (NULL)
    df.to_csv(CSV, index=False, na_rep="\\N")
    print(f"Saved {len(df):,} rows to {CSV.relative_to(ROOT)}")


if __name__ == "__main__":
    download()
    to_csv()
