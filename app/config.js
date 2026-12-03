// Configuración de la aplicación. Con demo: true funciona sin base de datos (datos de ejemplo, no guarda nada).
// Para usarla de verdad: demo: false y complete las dos claves (Supabase → Project Settings → API).
// La clave "anon" es pública por diseño; los permisos los aplica la base de datos (db/schema.sql).
window.EVERTOONS_CONFIG = {
  demo: true,
  SUPABASE_URL: '',
  SUPABASE_ANON_KEY: ''
};
