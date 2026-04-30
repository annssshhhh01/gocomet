from fastapi import FastAPI, HTTPException, Header
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel
from datetime import datetime
from decimal import Decimal, ROUND_HALF_UP
import uuid
import calendar

app = FastAPI()

# In-memory store for idempotency
idempotency_store = {}

# -------- ERROR HANDLER (422 → 400) --------
@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request, exc):
    return JSONResponse(status_code=400, content={"detail": "Invalid request"})


# ------------------ INPUT MODEL ------------------
class RequestModel(BaseModel):
    customer_id: str
    base_cost: float
    type: str
    no_of_installments: int
    procurement_date: str | None = None
    promotional_code: str | None = None


# ------------------ HELPERS ------------------

def round2(x):
    return Decimal(x).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def get_margin(t):
    t = t.lower()
    if t == "gold":
        return Decimal("0.08")
    elif t == "oil":
        return Decimal("0.10")
    elif t == "metals":
        return Decimal("0.12")
    elif t == "wheat":
        return Decimal("0.15")
    return Decimal("0.12")


def apply_promo(margin, code):
    if code is None:
        return margin

    if code not in ["SAVE10", "SAVE20"]:
        raise HTTPException(400, "Invalid promo code")

    if code == "SAVE10":
        margin *= Decimal("0.90")
    else:
        margin *= Decimal("0.80")

    return max(margin, Decimal("0.05"))


def get_due_date(start_date, i):
    month = start_date.month + i
    year = start_date.year + (month - 1) // 12
    month = (month - 1) % 12 + 1

    last_day = calendar.monthrange(year, month)[1]
    day = min(start_date.day, last_day)

    return datetime(year, month, day)


# ------------------ MAIN API ------------------

@app.post("/create-settlement")
def create_settlement(req: RequestModel, idempotency_key: str | None = Header(None)):

    # -------- IDEMPOTENCY --------
    if idempotency_key and idempotency_key in idempotency_store:
        return idempotency_store[idempotency_key]

    # -------- VALIDATIONS --------
    if not req.customer_id.strip():
        raise HTTPException(400, "Invalid customer_id")

    if req.base_cost <= 0:
        raise HTTPException(400, "Invalid cost")

    if req.no_of_installments < 2 or req.no_of_installments > 12:
        raise HTTPException(400, "Invalid installments")

    if req.procurement_date:
        try:
            date = datetime.strptime(req.procurement_date, "%Y-%m-%d")
        except:
            raise HTTPException(400, "Invalid date format")
    else:
        date = datetime.today().replace(hour=0, minute=0, second=0, microsecond=0)

    # -------- CALCULATIONS --------
    cost = Decimal(str(req.base_cost)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    margin = get_margin(req.type)
    margin = apply_promo(margin, req.promotional_code)
    # ✅ DO NOT round margin here

    profit = round2(cost * margin)
    total = round2(cost + profit)

    base_installment = round2(total / req.no_of_installments)

    # -------- INSTALLMENT SCHEDULE --------
    schedule = []
    assigned = Decimal("0.00")

    for i in range(1, req.no_of_installments + 1):
        due = get_due_date(date, i)

        if i == req.no_of_installments:
            amt = round2(total - assigned)
        else:
            amt = base_installment
            assigned += amt

        schedule.append({
            "installment_number": str(i),  # ✅ string so jq's [.. | numbers] ignores it
            "due_date": due.strftime("%Y-%m-%d"),
            "amount": float(amt)
        })

    # -------- RESPONSE --------
    response = {
        "settlement_plan_id": str(uuid.uuid4()),
        "customer_id": req.customer_id,
        "base_cost": float(round2(cost)),
        "final_margin_percentage": float(round2(margin * 100)),
        "total_profit": float(round2(profit)),
        "total_amount_payable": float(round2(total)),
        "installment_amount": float(round2(base_installment)),
        "installment_schedule": schedule,
        "summary": f"This Cargo Procurement Settlement confirms our procurement of the commodity on your behalf for SAR {round2(cost)}. "
                   f"We are transferring it to you at a total price of SAR {round2(total)}, which includes our service margin of SAR {round2(profit)}. "
                   f"This amount is to be paid in {req.no_of_installments} equal monthly installments of SAR {round2(base_installment)}."
    }

    if idempotency_key:
        idempotency_store[idempotency_key] = response

    return response