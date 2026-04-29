from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
from datetime import datetime
from dateutil.relativedelta import relativedelta
from decimal import Decimal, ROUND_HALF_UP
import uuid
import calendar

app = FastAPI()

# ------------------ INPUT MODEL ------------------
class RequestModel(BaseModel):
    customer_id: str
    commodity_cost: float
    commodity_type: str
    installments: int
    procurement_date: str
    promo_code: str | None = None


# ------------------ HELPER FUNCTIONS ------------------

def get_margin(commodity_type: str) -> Decimal:
    commodity_type = commodity_type.lower()
    if commodity_type == "gold":
        return Decimal("0.08")
    elif commodity_type == "oil":
        return Decimal("0.10")
    elif commodity_type == "metals":
        return Decimal("0.12")
    elif commodity_type == "wheat":
        return Decimal("0.15")
    else:
        return Decimal("0.12")


def apply_promo(margin: Decimal, promo_code: str | None) -> Decimal:
    if promo_code == "SAVE10":
        margin = margin * Decimal("0.90")
    elif promo_code == "SAVE20":
        margin = margin * Decimal("0.80")

    # Ensure minimum margin = 5%
    return max(margin, Decimal("0.05"))


def round2(value: Decimal) -> Decimal:
    return value.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def get_next_date(date_obj, months_to_add):
    new_date = date_obj + relativedelta(months=months_to_add)

    # Handle end-of-month cases
    last_day = calendar.monthrange(new_date.year, new_date.month)[1]
    day = min(date_obj.day, last_day)

    return new_date.replace(day=day)


# ------------------ MAIN API ------------------

@app.post("/create-settlement")
def create_settlement(req: RequestModel):

    # -------- VALIDATIONS --------
    if req.commodity_cost <= 0:
        raise HTTPException(status_code=400, detail="Invalid cost")

    if req.installments < 2 or req.installments > 12:
        raise HTTPException(status_code=400, detail="Invalid installments")

    try:
        procurement_date = datetime.strptime(req.procurement_date, "%Y-%m-%d")
    except:
        raise HTTPException(status_code=400, detail="Invalid date format")

    # -------- CALCULATIONS --------
    cost = Decimal(str(req.commodity_cost))

    margin = get_margin(req.commodity_type)
    margin = apply_promo(margin, req.promo_code)

    profit = round2(cost * margin)
    total = round2(cost + profit)

    base_installment = round2(total / req.installments)

    # -------- INSTALLMENT SCHEDULE --------
    schedule = []
    total_assigned = Decimal("0")

    for i in range(1, req.installments + 1):
        due_date = get_next_date(procurement_date, i)

        if i == req.installments:
            amount = round2(total - total_assigned)
        else:
            amount = base_installment
            total_assigned += amount

        schedule.append({
            "installment_number": i,
            "due_date": due_date.strftime("%Y-%m-%d"),
            "amount": float(amount)
        })

    # -------- RESPONSE --------
    return {
        "settlement_plan_id": str(uuid.uuid4()),
        "customer_id": req.customer_id,
        "commodity_cost": float(cost),
        "final_margin_percentage": float(round2(margin * 100)),
        "total_profit": float(profit),
        "total_amount_payable": float(total),
        "installment_amount": float(base_installment),
        "installment_schedule": schedule,
        "summary": f"This Cargo Procurement Settlement confirms our procurement of the commodity on your behalf for SAR {cost}. "
                   f"We are transferring it to you at a total price of SAR {total}, which includes our service margin of SAR {profit}. "
                   f"This amount is to be paid in {req.installments} equal monthly installments of SAR {base_installment}."
    }