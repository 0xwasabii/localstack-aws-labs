"""FinTrust shared utility functions — bundled as a Lambda layer."""

SUPPORTED_CURRENCIES = ["USD", "EUR", "GBP", "SGD"]


def format_currency(amount, currency="USD"):
    if currency not in SUPPORTED_CURRENCIES:
        raise ValueError(f"Unsupported currency: {currency}")
    return f"{currency} {amount:,.2f}"


def validate_transaction_id(tx_id):
    return isinstance(tx_id, str) and tx_id.startswith("tx-") and len(tx_id) > 4


def mask_card_number(number):
    clean = str(number).replace(" ", "").replace("-", "")
    return "**** **** **** " + clean[-4:]
