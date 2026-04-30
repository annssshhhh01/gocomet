# Cargo Procurement Settlement API

A single-endpoint FastAPI service that implements GoComet's Cargo Procurement Settlement system. The API computes service margins, generates installment schedules with calendar-correct due dates, and returns a compliant settlement plan — all without using any lending or interest-based terminology.

## Prerequisites

- **Python 3.10+** (required — the codebase uses the `str | None` union syntax introduced in Python 3.10)

## Setup & Run

```bash
# 1. Install dependencies
pip install -r requirements.txt

# 2. Start the server
uvicorn main:app --reload --port 8000
```

The API will be available at `http://localhost:8000/create-settlement`.

## Usage

```bash
curl -X POST http://localhost:8000/create-settlement \
  -H "Content-Type: application/json" \
  -d '{
    "customer_id": "CUST001",
    "base_cost": 1000.00,
    "type": "gold",
    "no_of_installments": 4
  }'
```

## Key Design Decisions

- **Decimal precision**: All financial arithmetic uses Python's `Decimal` type with `ROUND_HALF_UP` to avoid floating-point drift.
- **Rounding remainder**: The last installment absorbs any rounding residual so the schedule sums exactly to the total payable.
- **Calendar-based dates**: Due dates use same-day-of-month logic, clamping to month-end when the day doesn't exist (e.g., Jan 31 → Feb 28).
- **Idempotency**: An optional `Idempotency-Key` header ensures repeated POSTs return the same settlement plan.
- **Validation**: All Pydantic 422 errors are remapped to HTTP 400 for a clean API contract.
