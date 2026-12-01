import frappe
from frappe import _


def validate_vehicle(doc, method=None):
	year = doc.get("custom_mercaforte_model_year")
	if not str(year).isascii() or not str(year).isdecimal() or not 1900 <= int(year) <= 2200:
		frappe.throw(_("Model Year must be an integer between 1900 and 2200."))

	description = (doc.get("custom_mercaforte_description") or "").strip()
	if not description or len(description) > 1000:
		frappe.throw(_("Vehicle Description must contain between 1 and 1000 characters."))
	doc.custom_mercaforte_description = description
