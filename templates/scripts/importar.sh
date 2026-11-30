#!/usr/bin/env bash
set -euo pipefail

uso() {
  cat <<'EOF'
Uso:
  bash importar.sh CONTENEDOR_BACKEND SITIO [CSV_RELATIVO ...]

Completa el Setup Wizard si está pendiente y después carga los CSV de templates.
El sitio debe existir y tener ERPNext instalado. Un fallo del wizard detiene la carga.
Sin CSV_RELATIVO procesa todos los archivos configurados en orden de dependencia.
Las rutas opcionales son relativas a templates y deben ir entre comillas.

Ejemplos:
  bash importar.sh erpnext-dev-backend-1 localhost
  bash importar.sh erpnext-dev-backend-1 localhost "clientes/01 - Clientes.csv"

Usa Upsert: actualiza por el identificador reconocido por Frappe o inserta.
Los CSV sin identificador pueden crear duplicados si repites la carga.
Las referencias deben existir en el sitio o cargarse desde un CSV anterior.
Los registros exitosos quedan guardados aunque otros fallen.
EOF
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  uso
  exit 0
fi

if (( $# < 2 )); then
  uso >&2
  exit 2
fi

contenedor=$1
sitio=$2
shift 2

directorio_scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
directorio_templates=$(cd -- "$directorio_scripts/.." && pwd)
bench=/home/frappe/frappe-bench

for comando in docker tar; do
  command -v "$comando" >/dev/null 2>&1 || {
    printf 'No se encontró %s.\n' "$comando" >&2
    exit 1
  }
done

bash "$directorio_scripts/inicializar_wizard.sh" "$contenedor" "$sitio"

# El temporal pertenece a esta ejecución; los CSV originales no se modifican.
temporal=$(docker exec "$contenedor" mktemp -d /tmp/mercaforte-csv.XXXXXXXX)
limpiar() {
  if ! docker exec "$contenedor" rm -rf -- "$temporal"; then
    printf 'No se pudo eliminar el temporal %s:%s.\n' "$contenedor" "$temporal" >&2
  fi
}
trap limpiar EXIT

tar -C "$directorio_templates" -cf - . |
  docker exec -i "$contenedor" tar --no-same-owner --no-same-permissions \
    -xf - -C "$temporal"
docker exec --workdir "$bench/sites" "$contenedor" \
  "$bench/env/bin/python" -u "$temporal/scripts/importar_csv.py" \
  --site "$sitio" --templates "$temporal" "$@"
