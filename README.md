# Mini cartas de Puño y Letra

Mini aplicación web: cada persona crea su cordel, lo comparte, y sus amigos le cuelgan mini cartas
(hasta 400 caracteres) que solo se pueden leer a partir de la fecha elegida: Nochevieja, Reyes
(o la Navidad ortodoxa en ruso) o una fecha propia. Disponible en español, inglés, francés, alemán,
italiano y ruso.

- `index.html`: toda la app (HTML, CSS y JavaScript, sin dependencias).
- `supabase.sql`: base de datos y reglas de seguridad para Supabase.

Si `CONFIG.supabaseUrl` está vacío, la app funciona en **modo demostración** (guarda solo en el navegador).

## Puesta en marcha

### 1. Supabase (base de datos)
1. Crea una cuenta en https://supabase.com y un proyecto nuevo (plan gratuito). Región: la más cercana (p. ej. Frankfurt o París).
2. En el menú del proyecto, abre **SQL Editor**, pega el contenido de `supabase.sql` y pulsa **Run**.
3. En **Project Settings → API** (o **API Keys**) copia:
   - la **Project URL** (`https://xxxx.supabase.co`);
   - la clave **publishable** o **anon public**. **Nunca** la `secret` ni la `service_role`.

### 2. Configurar la app
En `index.html`, busca `const CONFIG` y rellena:

```js
const CONFIG = {
  supabaseUrl: 'https://xxxx.supabase.co',
  supabaseKey: 'tu-clave-publica',
  donarUrl: 'https://ko-fi.com/tunombre'
};
```

La clave pública está pensada para ir en la web: la seguridad la ponen las funciones de `supabase.sql`
(las tablas no se pueden leer directamente; el texto de las cartas solo sale con el código y a partir de la fecha).

### 3. Publicar con GitHub Pages
En el repositorio: **Settings → Pages → Build and deployment → Deploy from a branch**, rama `main`, carpeta `/ (root)`.
En un par de minutos la app estará en `https://TU-USUARIO.github.io/minicartas/`.

## Seguridad y límites
- Código de acceso de 8 caracteres, guardado cifrado (bcrypt). Si se pierde, no se puede recuperar.
- Máximo 10 intentos fallidos por hora y cordel.
- Máximo 300 cartas por cordel y 10 por minuto.
- Quien cuelga una carta puede descolgarla desde el mismo navegador.

## Pendiente
- Página de privacidad (RGPD): la app guarda nombres y mensajes personales.
- Revisión por nativos de las frases de inspiración en francés, alemán, italiano y ruso.
- Supabase gratuito pausa el proyecto tras 7 días sin actividad: durante la campaña no ocurre, pero conviene saberlo.
