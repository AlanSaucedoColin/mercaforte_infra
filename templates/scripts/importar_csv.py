#!/usr/bin/env python3
"""Carga CSV con Data Import y roles con la API documental; los datos están en los CSV."""

import argparse
import csv
import sys
from pathlib import Path


# Sólo rutas, DocTypes y orden de carga. Los valores provienen de los CSV.
IMPORTACIONES = (
    ("almacenes/01 - Almacenes.csv", "Warehouse"),
    ("proveedores/01 - Proveedores.csv", "Supplier"),
    ("clientes/00 - Grupos de clientes.csv", "Customer Group"),
    ("clientes/01 - Clientes.csv", "Customer"),
    ("catalogo-productos/01 - Productos.csv", "Item"),
    ("catalogo-productos/02 - Reglas de precios.csv", "Pricing Rule"),
    ("catalogo-productos/03 - Deshabilitar unidades de medida.csv", "UOM"),
    ("acceso-operador/00 - Rol operador.csv", "Role"),
    ("acceso-operador/01 - Permisos del rol por documento.csv", "Custom DocPerm"),
    ("acceso-operador/02 - Acceso del rol a reportes.csv", "Custom Role"),
    ("acceso-operador/03 - Usuario operador.csv", "User"),
    ("acceso-operador/04 - Restricciones del usuario.csv", "User Permission"),
)


def argumentos():
    parser = argparse.ArgumentParser(
        description=(
            "Importa los CSV con Data Import y crea o actualiza roles con la API de Frappe. "
            "Ejecutar mediante importar.sh. Los CSV sin identificador pueden "
            "crear duplicados al repetir la carga."
        )
    )
    parser.add_argument("--site", required=True, help="Sitio de Frappe.")
    parser.add_argument("--templates", required=True, type=Path)
    parser.add_argument("csv", nargs="*", help="Rutas relativas a templates.")
    args = parser.parse_args()

    conocidos = {ruta for ruta, _ in IMPORTACIONES}
    desconocidos = set(args.csv) - conocidos
    if desconocidos:
        parser.error("CSV no configurados: " + ", ".join(sorted(desconocidos)))

    args.importaciones = [
        (ruta, doctype)
        for ruta, doctype in IMPORTACIONES
        if not args.csv or ruta in args.csv
    ]
    args.templates = args.templates.resolve()
    for ruta, _ in args.importaciones:
        if not (args.templates / ruta).is_file():
            parser.error(f"No existe el CSV: {args.templates / ruta}")
    return args


def importar_roles(frappe, archivo):
    # Role no permite Data Import; se guarda con las validaciones de su DocType.
    with archivo.open(encoding="utf-8-sig", newline="") as fuente:
        lector = csv.DictReader(fuente)
        if lector.fieldnames != ["role_name", "desk_access", "disabled"]:
            raise RuntimeError("Columnas de Role esperadas: role_name, desk_access, disabled.")
        filas = list(lector)

    if not filas:
        raise RuntimeError("El CSV de roles está vacío.")

    for fila in filas:
        nombre = fila["role_name"].strip()
        if not nombre:
            raise RuntimeError("El nombre del rol es obligatorio.")
        existe = frappe.db.exists("Role", nombre)
        rol = frappe.get_doc("Role", nombre) if existe else frappe.new_doc("Role")
        rol.update({
            "role_name": nombre,
            "desk_access": int(fila["desk_access"]),
            "disabled": int(fila["disabled"]),
        })
        rol.save()
        frappe.db.commit()
        accion = "actualizado" if existe else "creado"
        print(f"Rol {accion}: {rol.name}", flush=True)


def importar(frappe, importer_class, raiz, ruta, doctype):
    print(f"\n{ruta} -> {doctype}", flush=True)
    # Los encabezados de estos CSV están en español; no se reescribe el archivo.
    frappe.local.lang = "es"
    if doctype == "Role":
        importar_roles(frappe, raiz / ruta)
        return

    data_import = frappe.new_doc("Data Import")
    data_import.reference_doctype = doctype
    data_import.import_type = "Insert or Update Records"
    data_import.mute_emails = 1
    importer = importer_class(
        doctype=doctype,
        file_path=str(raiz / ruta),
        data_import=data_import,
        console=True,
    )

    # Frappe permite omitir columnas desconocidas; aquí deben cargarse todas.
    omitidas = [
        columna.header_title
        for columna in importer.import_file.header.columns
        if columna.skip_import
    ]
    if omitidas:
        raise RuntimeError("Columnas sin importar: " + ", ".join(map(str, omitidas)))

    # Cada CSV conserva su propio registro y log nativo de importación.
    data_import.insert()
    frappe.db.commit()
    print(f"Data Import: {data_import.name}", flush=True)
    logs = importer.import_data()
    if importer.blocked_by_warnings or logs is None:
        frappe.db.rollback()
        raise RuntimeError("Frappe bloqueó el CSV; revisa los mensajes anteriores.")

    fallidos = [log for log in logs if not log.get("success")]
    exitosos = len(logs) - len(fallidos)
    completo = bool(logs) and not fallidos and len(logs) == data_import.payload_count
    estado = "Success" if completo else ("Partial Success" if exitosos else "Error")
    data_import.db_set("status", estado)
    frappe.db.commit()
    print(f"{ruta}: {exitosos} correctos; {len(fallidos)} fallidos.", flush=True)

    if not completo:
        for log in frappe.get_all(
            "Data Import Log",
            filters={"data_import": data_import.name, "success": 0},
            fields=["row_indexes", "messages", "exception"],
            order_by="log_index",
        ):
            detalle = log.messages or log.exception or "Error sin detalle."
            print(f"{ruta}, filas {log.row_indexes}: {detalle}", file=sys.stderr)
        raise RuntimeError(
            f"Carga incompleta ({estado}). Los registros exitosos ya están guardados."
        )


def main():
    args = argumentos()
    # Frappe sólo se importa dentro del backend, después de procesar --help.
    import frappe
    from frappe.core.doctype.data_import.importer import Importer

    frappe.init(site=args.site)
    try:
        frappe.connect()
        for ruta, doctype in args.importaciones:
            try:
                importar(frappe, Importer, args.templates, ruta, doctype)
            except Exception as error:
                frappe.db.rollback()
                print(f"ERROR en {ruta}: {error}", file=sys.stderr)
                return 1
        return 0
    finally:
        frappe.destroy()


if __name__ == "__main__":
    sys.exit(main())
