# Modelo de datos v1

| Tabla | Equivale en el libro v11 | Nota |
| --- | --- | --- |
| perfil | Config U13:X17 | Usuarios ligados a auth.users; rol propietario, encargado o vendedora |
| parametro | Config C5:C33 | IVA, IT, descuento máximo, etc. (jsonb) |
| marca, vendedora, medio_pago | Config R, J, H | Listas editables |
| producto | Productos | Una fila por código + letra + color + talla |
| movimiento | Movimientos | Registro único; no se borra ni se edita (trigger); se anula con motivo |
| v_stock | Kardex / snapshot | Stock vigente por variante |
| egreso | Egresos | Lo registra el encargado; el propietario solo marca el deducible |
| retiro | Retiros | Solo el propietario |
| plan_cuenta, comprobante, diario_linea | Plan_Cuentas, Diario | Cada comprobante debe cuadrar (Debe = Haber) |

Funciones: `registrar_venta` (venta atómica: stock, descuento máximo, factura pendiente, un solo bloqueo) y `anular_movimiento`.

## Mejoras frente a Sheets
- Movimientos inmutables y anulación con quién y por qué.
- Asientos que no se pueden guardar descuadrados.
- Permisos aplicados en el servidor (RLS), no solo en la pantalla.
- Stock calculado en una vista, sin leer miles de filas.

## Pendiente
- Costo promedio móvil y costo fijo de salida (cierre nocturno).
- Generación de asientos desde movimientos, egresos y pagos.
- Migración del libro y panel (consultas por día, mes, marca, modelo, talla).
