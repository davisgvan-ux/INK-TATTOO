# INK & CODE | Tattoo Studio — Guía de Despliegue en la Nube

Este paquete convierte tu página original (que usaba `localStorage` solo en el navegador local) en una aplicación web real en la nube con **base de datos PostgreSQL**, **autenticación segura**, **bloqueo real contra doble reserva** y **panel de tatuador compartido entre dispositivos**.

## Qué incluye este paquete

- `index.html` — Página principal migrada a Supabase (mismo diseño y funciones, sin contraseñas quemadas en el código).
- `config.js` — Archivo donde pegas la URL y la clave pública (`anon`) de tu proyecto Supabase.
- `supabase/schema.sql` — Script SQL que crea tablas (`profiles`, `bookings`), políticas de seguridad (RLS), funciones RPC y el bloqueo automático anti-cruces.
- `vercel.json` y `netlify.toml` — Configuración lista con cabeceras de seguridad para publicar en Vercel o Netlify gratis.

---

## Paso 1: Crear la base de datos en Supabase (gratis)

1. Entra a [https://supabase.com](https://supabase.com) y crea una cuenta gratuita.
2. Haz clic en **New Project**, elige un nombre (ej. `ink-and-code`), define una contraseña para la base de datos y selecciona una región cercana (ej. `us-east-1`).
3. Espera ~1 minuto a que el proyecto termine de crearse.
4. En el menú izquierdo, entra a **SQL Editor** -> **New query**.
5. Abre el archivo `supabase/schema.sql` de esta carpeta, copia **todo su contenido**, pégalo en el editor y haz clic en **Run**.
   - Debe terminar con el mensaje `Success. No rows returned`.
6. (Recomendado para registro rápido de clientes) Ve a **Authentication** -> **Providers** -> **Email**:
   - Si quieres que los clientes puedan registrarse y agendar de inmediato sin ir a confirmar correo, desactiva **Confirm email** y guarda los cambios.
   - Si prefieres validar correos reales, déjalo activado (la página ya maneja ambos casos automáticamente).

---

## Paso 2: Conectar `config.js`

1. En tu proyecto de Supabase, ve a **Project Settings** (icono de engranaje abajo a la izquierda) -> **API**.
2. Copia:
   - **Project URL** (ej. `https://abcdefghijklm.supabase.co`)
   - **anon / public key** (empieza por `eyJ...` o `sb_publishable_...`)
3. Abre `config.js` y reemplaza ambos valores:

```js
window.INK_AND_CODE_CONFIG = {
  SUPABASE_URL: 'https://TU-PROYECTO-REAL.supabase.co',
  SUPABASE_ANON_KEY: 'TU_CLAVE_ANON_REAL'
};
```

> **Importante:** Nunca uses la clave `service_role` en `config.js`. Solo se usa la clave `anon` (pública).

---

## Paso 3: Publicar la página en la nube (elige una opción, ambas son gratis)

### Opción A: Netlify (la más rápida — arrastrar y soltar)
1. Entra a [https://app.netlify.com/drop](https://app.netlify.com/drop) e inicia sesión.
2. Arrastra la carpeta completa `ink-and-code-cloud` (con `index.html`, `config.js` y `netlify.toml`).
3. En segundos tendrás una URL HTTPS lista para compartir (ej. `https://ink-and-code.netlify.app`).

### Opción B: Vercel (recomendada si usas GitHub)
1. Sube esta carpeta a un repositorio en GitHub.
2. Entra a [https://vercel.com](https://vercel.com), haz clic en **Add New Project** e importa tu repositorio.
3. No necesitas configurar comandos de build (Framework Preset: **Other**). Haz clic en **Deploy**.
4. Cada vez que hagas `git push`, tu sitio se actualizará automáticamente.

---

## Paso 4: Configurar tu cuenta de Tatuador (Admin)

Por seguridad, ya no existe una contraseña fija dentro del HTML. Para activar tu cuenta de administrador:

1. Abre tu página ya publicada en la nube.
2. Haz clic en **Iniciar sesión** -> **Crear cuenta** y regístrate con tu correo real de tatuador (ej. `admin@inkandcode.com`).
3. Ve a Supabase -> **SQL Editor** y ejecuta esta línea reemplazando el correo por el tuyo:

```sql
UPDATE public.profiles
SET role = 'admin'
WHERE lower(email) = 'admin@inkandcode.com';
```

4. Recarga tu página (o cierra sesión y vuelve a entrar). Verás habilitado el **Panel del Tatuador (Admin)** con todas las solicitudes en tiempo real.

---

## Paso 5: Configurar URL de redirección en Supabase (si activaste confirmación de correo)

1. En Supabase ve a **Authentication** -> **URL Configuration**.
2. En **Site URL**, pega la dirección final de tu página (ej. `https://tu-sitio.vercel.app`).
3. Guarda los cambios.

---

## Checklist rápida para verificar que todo funciona al 100 %

- [ ] Registra una cuenta de prueba como cliente desde tu celular o una pestaña de incógnito.
- [ ] Agenda una cita para mañana o el próximo día hábil (lunes a sábado).
- [ ] Inicia sesión con tu cuenta de Tatuador (Admin) en otro navegador o computador y verifica que aparezca la cita en **Panel del Tatuador**.
- [ ] Acepta la cita y comprueba que al cliente le cambie el estado a **Confirmada por el artista**.
- [ ] Rechaza o cancela una cita y comprueba que el bloque horario vuelva a quedar disponible de inmediato.
