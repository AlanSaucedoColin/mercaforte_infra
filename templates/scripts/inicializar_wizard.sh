#!/usr/bin/env bash
set -euo pipefail

uso() {
  cat <<'EOF'
Uso:
  bash inicializar_wizard.sh CONTENEDOR_BACKEND SITIO

Completa el Setup Wizard oficial de ERPNext con los datos de Mercaforte.
El sitio debe existir y tener ERPNext instalado.
Si el wizard ya está completado, termina sin reaplicar la configuración.
El ejercicio fiscal abarca el año natural de ejecución en Ciudad de México.

Ejemplo:
  bash inicializar_wizard.sh erpnext-dev-backend-1 localhost
EOF
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  uso
  exit 0
fi

if (( $# != 2 )) || [[ -z ${1:-} || -z ${2:-} ]]; then
  uso >&2
  exit 2
fi

command -v docker >/dev/null 2>&1 || {
  printf 'No se encontró docker.\n' >&2
  exit 1
}

contenedor=$1
sitio=$2
bench=/home/frappe/frappe-bench

docker exec -i --workdir "$bench/sites" "$contenedor" \
  "$bench/env/bin/python" -u - "$sitio" <<'PY'
import sys
from datetime import datetime
from zoneinfo import ZoneInfo

import frappe
from frappe.desk.page.setup_wizard.setup_wizard import setup_complete


DATOS = {
    "language": "Español",
    "country": "Mexico",
    "timezone": "America/Mexico_City",
    "currency": "MXN",
    "full_name": "Alan Saucedo Colin",
    "email": "alansaucedocolin@gmail.com",
    "password": "Saca95-2015alan",
    "company_name": "Mercaforte",
    "company_abbr": "Merca",
    "chart_of_accounts": "Mexico - Plan de Cuentas",
    "persona_industry": "Wholesale / Distribution",
    "module_accounting": 1,
    "module_stock": 1,
}


def comprobar(doctype, nombre, esperados):
    doc = frappe.get_doc(doctype, nombre)
    diferencias = [campo for campo, valor in esperados.items() if doc.get(campo) != valor]
    if diferencias:
        raise RuntimeError(
            f"{doctype} {nombre}: valores inesperados en {', '.join(diferencias)}."
        )


def main():
    sitio = sys.argv[1]
    frappe.init(site=sitio)
    try:
        frappe.connect()
        if "erpnext" not in frappe.get_installed_apps():
            raise RuntimeError(f"ERPNext no está instalado en {sitio}.")

        if frappe.is_setup_complete():
            print(f"{sitio}: el Setup Wizard ya está completado.")
            return 0

        frappe.set_user("Administrator")
        frappe.local.lang = "es"
        anio = datetime.now(ZoneInfo(DATOS["timezone"])).year
        datos = {
            **DATOS,
            "fy_start_date": f"{anio}-01-01",
            "fy_end_date": f"{anio}-12-31",
        }

        print(f"{sitio}: completando el Setup Wizard para {datos['company_name']}.")
        resultado = setup_complete(datos)
        # El método también puede devolver "ok" si otra ejecución tiene el lock.
        if not resultado or resultado.get("status") != "ok" or not frappe.is_setup_complete():
            raise RuntimeError("El Setup Wizard no terminó; revisa el estado del sitio.")

        comprobar("Company", datos["company_name"], {
            "abbr": datos["company_abbr"],
            "country": datos["country"],
            "default_currency": datos["currency"],
            "chart_of_accounts": datos["chart_of_accounts"],
        })
        comprobar("User", datos["email"], {
            "full_name": datos["full_name"],
            "enabled": 1,
            "user_type": "System User",
        })
        if "System Manager" not in frappe.get_roles(datos["email"]):
            raise RuntimeError("El usuario inicial no tiene el rol System Manager.")

        comprobar("System Settings", "System Settings", {
            "language": "es",
            "country": datos["country"],
            "time_zone": datos["timezone"],
            "currency": datos["currency"],
        })
        comprobar("Global Defaults", "Global Defaults", {
            "default_company": datos["company_name"],
            "default_currency": datos["currency"],
            "country": datos["country"],
        })
        if not frappe.db.exists("Fiscal Year", {
            "year_start_date": datos["fy_start_date"],
            "year_end_date": datos["fy_end_date"],
        }):
            raise RuntimeError(f"No se creó el ejercicio fiscal {anio}.")

        frappe.db.commit()
        print(
            f"{sitio}: Setup Wizard completado. "
            f"Empresa: {datos['company_name']} ({datos['company_abbr']}). "
            f"Usuario: {datos['email']}. Ejercicio fiscal: {anio}."
        )
        return 0
    except Exception as error:
        # El wizard nativo hace commits internos; un error no implica deshacerlo entero.
        if frappe.db:
            frappe.db.rollback()
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    finally:
        frappe.destroy()


sys.exit(main())
PY
