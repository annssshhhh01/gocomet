# Cargo Procurement Settlement API

This service is built with Python 3.10+ (the `str | None` union syntax requires 3.10 minimum) and FastAPI. It exposes a single POST endpoint `/create-settlement` that calculates a commodity procurement settlement plan, including margin, profit, total payable, and a monthly installment schedule with due dates.

## Requirements
- Python 3.10+
- pip

## Setup & Run

Install dependencies:
pip install -r requirements.txt

Start the server:
uvicorn main:app --reload

The API will be available at http://127.0.0.1:8000. Interactive docs at http://127.0.0.1:8000/docs.