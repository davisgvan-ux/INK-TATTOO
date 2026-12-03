/**
 * Configuración de conexión con Supabase — INK & CODE
 *
 * Cómo obtener estos dos valores (100% gratis en supabase.com):
 * 1. Entra a tu proyecto en https://supabase.com/dashboard
 * 2. Ve a: Project Settings (icono de engranaje) -> API
 * 3. Copia "Project URL" y "anon / public key" y pégalos abajo.
 *
 * Nota de seguridad: la clave "anon" (public) es segura para usar en el navegador
 * porque toda la protección de datos se controla en PostgreSQL con Row Level Security (RLS).
 * NUNCA pegues aquí la clave "service_role".
 */
window.INK_AND_CODE_CONFIG = {
  SUPABASE_URL: 'https://TU-PROYECTO.supabase.co',
  SUPABASE_ANON_KEY: 'TU_SUPABASE_ANON_PUBLIC_KEY'
};
