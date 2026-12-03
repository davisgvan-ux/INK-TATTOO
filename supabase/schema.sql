-- ============================================================================
-- INK & CODE | Tattoo Studio — Esquema de Base de Datos para Supabase
-- Ejecuta este archivo completo en: Supabase Dashboard -> SQL Editor -> Run
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Tabla de perfiles (vinculada a auth.users de Supabase)
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email TEXT NOT NULL UNIQUE,
  full_name TEXT NOT NULL CHECK (char_length(trim(full_name)) >= 2 AND char_length(full_name) <= 90),
  phone TEXT NOT NULL DEFAULT '',
  role TEXT NOT NULL DEFAULT 'client' CHECK (role IN ('client', 'admin')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Trigger: crear perfil automáticamente al registrarse un usuario
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_name TEXT;
  v_phone TEXT;
BEGIN
  v_name := COALESCE(NULLIF(trim(NEW.raw_user_meta_data->>'full_name'), ''), split_part(NEW.email, '@', 1));
  v_phone := COALESCE(trim(NEW.raw_user_meta_data->>'phone'), '');

  INSERT INTO public.profiles (id, email, full_name, phone, role)
  VALUES (NEW.id, lower(NEW.email), v_name, v_phone, 'client')
  ON CONFLICT (id) DO UPDATE
    SET email = EXCLUDED.email,
        full_name = EXCLUDED.full_name,
        phone = CASE WHEN EXCLUDED.phone <> '' THEN EXCLUDED.phone ELSE public.profiles.phone END;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- 3. Función auxiliar para verificar si el usuario autenticado es Admin (Tatuador)
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND role = 'admin'
  );
$$;

-- 4. Tabla de reservas (bookings)
CREATE TABLE IF NOT EXISTS public.bookings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  client_name TEXT NOT NULL CHECK (char_length(trim(client_name)) >= 2 AND char_length(client_name) <= 90),
  client_email TEXT NOT NULL,
  phone TEXT NOT NULL CHECK (char_length(trim(phone)) >= 7 AND char_length(phone) <= 20),
  artist_id TEXT NOT NULL DEFAULT 'artista-principal',
  artist_name TEXT NOT NULL DEFAULT 'Artista principal de INK & CODE',
  booking_date DATE NOT NULL,
  booking_time TEXT NOT NULL CHECK (booking_time ~ '^\d{2}:\d{2}$'),
  end_time TEXT NOT NULL CHECK (end_time ~ '^\d{2}:\d{2}$'),
  style TEXT NOT NULL CHECK (style IN (
    'Fine line',
    'Blackwork',
    'Realismo',
    'Diseño personalizado',
    'Otro / No estoy seguro'
  )),
  duration_minutes INTEGER NOT NULL CHECK (duration_minutes IN (60, 120, 180)),
  zone TEXT NOT NULL DEFAULT '' CHECK (char_length(zone) <= 150),
  idea TEXT NOT NULL CHECK (char_length(trim(idea)) >= 5 AND char_length(idea) <= 1500),
  status TEXT NOT NULL DEFAULT 'Pendiente' CHECK (status IN ('Pendiente', 'Confirmada', 'Rechazada', 'Cancelada')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_bookings_artist_date
  ON public.bookings (artist_id, booking_date)
  WHERE status IN ('Pendiente', 'Confirmada');

CREATE INDEX IF NOT EXISTS idx_bookings_user_id
  ON public.bookings (user_id, booking_date DESC);

-- 5. Trigger: validación de jornada laboral, anti-cruces atómico y cálculo de hora fin
CREATE OR REPLACE FUNCTION public.validate_and_lock_booking()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_start_min INTEGER;
  v_end_min INTEGER;
  v_expected_duration INTEGER;
  v_studio_now TIMESTAMP;
  v_slot_timestamp TIMESTAMP;
BEGIN
  NEW.updated_at := NOW();

  -- Si el estado no bloquea horario (Rechazada / Cancelada), no requiere validación de cruce
  IF NEW.status NOT IN ('Pendiente', 'Confirmada') THEN
    RETURN NEW;
  END IF;

  -- Duración oficial según estilo
  v_expected_duration := CASE NEW.style
    WHEN 'Fine line' THEN 60
    WHEN 'Blackwork' THEN 120
    WHEN 'Realismo' THEN 180
    WHEN 'Diseño personalizado' THEN 120
    ELSE 60
  END;
  NEW.duration_minutes := v_expected_duration;

  -- Validar domingo cerrado (0 = domingo en PostgreSQL)
  IF EXTRACT(DOW FROM NEW.booking_date) = 0 THEN
    RAISE EXCEPTION 'El domingo el estudio permanece cerrado.';
  END IF;

  v_start_min := split_part(NEW.booking_time, ':', 1)::INTEGER * 60 + split_part(NEW.booking_time, ':', 2)::INTEGER;
  v_end_min := v_start_min + NEW.duration_minutes;

  -- Validar jornada: 10:00–13:00 (600–780) o 14:00–18:00 (840–1080), en bloques de 30 min
  IF NOT (
    (v_start_min >= 600 AND v_end_min <= 780 AND (v_start_min - 600) % 30 = 0)
    OR
    (v_start_min >= 840 AND v_end_min <= 1080 AND (v_start_min - 840) % 30 = 0)
  ) THEN
    RAISE EXCEPTION 'El horario seleccionado no se ajusta a la jornada del estudio.';
  END IF;

  -- Validar fecha/hora futura en hora de Colombia (America/Bogota) al crear la reserva
  IF TG_OP = 'INSERT' THEN
    v_studio_now := NOW() AT TIME ZONE 'America/Bogota';
    v_slot_timestamp := NEW.booking_date + make_interval(mins => v_start_min);
    IF v_slot_timestamp <= v_studio_now THEN
      RAISE EXCEPTION 'La fecha u horario seleccionado ya pasó.';
    END IF;
  END IF;

  -- Recalcular hora fin exacta en el servidor
  NEW.end_time := lpad((v_end_min / 60)::TEXT, 2, '0') || ':' || lpad((v_end_min % 60)::TEXT, 2, '0');

  -- Bloqueo transaccional por artista + fecha para evitar reservas simultáneas (race conditions)
  PERFORM pg_advisory_xact_lock(hashtext(NEW.artist_id || ':' || NEW.booking_date::TEXT));

  -- Verificar cruce con citas activas (Pendiente o Confirmada)
  IF EXISTS (
    SELECT 1
    FROM public.bookings b
    WHERE b.id <> NEW.id
      AND b.artist_id = NEW.artist_id
      AND b.booking_date = NEW.booking_date
      AND b.status IN ('Pendiente', 'Confirmada')
      AND v_start_min < (
        split_part(b.booking_time, ':', 1)::INTEGER * 60
        + split_part(b.booking_time, ':', 2)::INTEGER
        + b.duration_minutes
      )
      AND v_end_min > (
        split_part(b.booking_time, ':', 1)::INTEGER * 60
        + split_part(b.booking_time, ':', 2)::INTEGER
      )
  ) THEN
    RAISE EXCEPTION 'BOOKING_CONFLICT: Ese horario acaba de ocuparse.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_and_lock_booking ON public.bookings;
CREATE TRIGGER trg_validate_and_lock_booking
  BEFORE INSERT OR UPDATE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_and_lock_booking();

-- 6. Row Level Security (RLS)
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;

-- Políticas de profiles
DROP POLICY IF EXISTS "Users can view own profile" ON public.profiles;
CREATE POLICY "Users can view own profile"
  ON public.profiles FOR SELECT
  USING (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Users can update own contact info" ON public.profiles;
CREATE POLICY "Users can update own contact info"
  ON public.profiles FOR UPDATE
  USING (auth.uid() = id)
  WITH CHECK (
    auth.uid() = id
    AND role = (SELECT p.role FROM public.profiles p WHERE p.id = auth.uid())
  );

-- Políticas de bookings
DROP POLICY IF EXISTS "Clients view own bookings, admin views all" ON public.bookings;
CREATE POLICY "Clients view own bookings, admin views all"
  ON public.bookings FOR SELECT
  USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "Clients create own pending bookings" ON public.bookings;
CREATE POLICY "Clients create own pending bookings"
  ON public.bookings FOR INSERT
  WITH CHECK (
    auth.uid() = user_id
    AND NOT public.is_admin()
    AND status = 'Pendiente'
  );

DROP POLICY IF EXISTS "Admin can update bookings" ON public.bookings;
CREATE POLICY "Admin can update bookings"
  ON public.bookings FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 7. Funciones RPC seguras

-- 7.1 Consultar bloques ocupados de una fecha SIN exponer datos personales de otros clientes
CREATE OR REPLACE FUNCTION public.get_booked_slots(
  p_date DATE,
  p_artist_id TEXT DEFAULT 'artista-principal'
)
RETURNS TABLE (
  booking_time TEXT,
  duration_minutes INTEGER
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT b.booking_time, b.duration_minutes
  FROM public.bookings b
  WHERE b.booking_date = p_date
    AND b.artist_id = p_artist_id
    AND b.status IN ('Pendiente', 'Confirmada');
$$;

GRANT EXECUTE ON FUNCTION public.get_booked_slots(DATE, TEXT) TO anon, authenticated;

-- 7.2 Permitir que el cliente cancele solo sus propias citas activas
CREATE OR REPLACE FUNCTION public.cancel_my_booking(p_booking_id UUID)
RETURNS public.bookings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_updated public.bookings;
BEGIN
  UPDATE public.bookings
  SET status = 'Cancelada',
      updated_at = NOW()
  WHERE id = p_booking_id
    AND user_id = auth.uid()
    AND status IN ('Pendiente', 'Confirmada')
  RETURNING * INTO v_updated;

  IF v_updated.id IS NULL THEN
    RAISE EXCEPTION 'No se encontró una cita activa que puedas cancelar.';
  END IF;

  RETURN v_updated;
END;
$$;

GRANT EXECUTE ON FUNCTION public.cancel_my_booking(UUID) TO authenticated;

-- 7.3 Permitir que el tatuador (Admin) acepte o rechace citas
CREATE OR REPLACE FUNCTION public.admin_update_booking_status(
  p_booking_id UUID,
  p_status TEXT
)
RETURNS public.bookings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_updated public.bookings;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo el tatuador administrador puede realizar esta acción.';
  END IF;

  IF p_status NOT IN ('Confirmada', 'Rechazada') THEN
    RAISE EXCEPTION 'Estado no válido.';
  END IF;

  UPDATE public.bookings
  SET status = p_status,
      updated_at = NOW()
  WHERE id = p_booking_id
    AND status <> 'Cancelada'
  RETURNING * INTO v_updated;

  IF v_updated.id IS NULL THEN
    RAISE EXCEPTION 'No se encontró la cita o ya fue cancelada por el cliente.';
  END IF;

  RETURN v_updated;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_update_booking_status(UUID, TEXT) TO authenticated;

-- ============================================================================
-- PASO FINAL (manual, después de crear tu cuenta de tatuador en la página):
-- Reemplaza el correo y ejecuta esta línea en el SQL Editor para darte rol Admin:
--
-- UPDATE public.profiles
-- SET role = 'admin'
-- WHERE lower(email) = 'admin@inkandcode.com';
-- ============================================================================
