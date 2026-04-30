# Cargo Procurement Settlement API

This project implements a backend service for Cargo Procurement Settlement 
using FastAPI in Python 3.10+. The API accepts commodity procurement details, 
applies category-based service margins with optional promotional adjustments, 
calculates the total payable amount, and generates a monthly installment 
schedule with correct rounding and date handling. The implementation ensures 
strict adherence to the provided specification, including input validation, 
error handling (mapped to HTTP 400), and idempotency support via the 
Idempotency-Key header.

## Requirements
- Python 3.10+ (str | None union syntax requires 3.10 minimum)

## Setup & Run

1. Install dependencies:
   pip install -r requirements.txt

2. Run the server:
   python -m uvicorn main:app --reload

3. Access API docs:
   http://127.0.0.1:8000/docs