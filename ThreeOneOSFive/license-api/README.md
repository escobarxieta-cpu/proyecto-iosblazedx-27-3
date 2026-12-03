# Blazed X Injector Premium — License API and Telegram bots

Este módulo se entrega separado del repositorio como un sistema de servidor. Incluye una API de licencias, un bot administrador y un bot para revendedores.

## Configuración

1. Copia `.env.example` a `.env` dentro de esta carpeta.
2. Pega manualmente los tokens nuevos de Telegram en `.env`:

```env
TELEGRAM_ADMIN_BOT_TOKEN=TOKEN_DEL_BOT_ADMIN
TELEGRAM_RESELLER_BOT_TOKEN=TOKEN_DEL_BOT_RESELLER
TELEGRAM_ADMIN_IDS=9160287349
SUPABASE_DB_URL=postgresql://postgres.PROJECT_REF:PASSWORD@HOST.pooler.supabase.com:5432/postgres
API_HOST=0.0.0.0
API_PORT=8080
```

No incluyas `.env` en GitHub ni lo envíes por chat. Si un token se expone, revócalo en @BotFather y genera otro.

## Ejecutar

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python main.py
```

La API responde en `/health` y la app iPhone usa:

```text
POST /v1/licenses/activate
```

con `key` y `device_id`. El servidor vincula la key al primer iPhone que la activa y rechaza intentos posteriores desde otro `device_id`.

La app también consulta `POST /v1/licenses/validate` al iniciar, al volver a primer plano y periódicamente mientras está activa. Así se revoca el acceso cuando una licencia vence o se bloquea, siempre que el servidor sea accesible. Si no hay conexión no se autoriza una sesión nueva.

## Desplegar en Render

1. Crea un **Web Service** de Python apuntando a `license-api` (Root Directory).
2. Build Command: `pip install -r requirements.txt`.
3. Start Command: `python main.py` (el servidor escucha en el puerto `PORT` de Render).
4. Configura `TELEGRAM_ADMIN_BOT_TOKEN` y `TELEGRAM_ADMIN_IDS` en **Environment**. Si también utilizarás el bot de revendedores, configura `TELEGRAM_RESELLER_BOT_TOKEN`.
5. En Supabase, crea un proyecto y abre **Connect → Session pooler** (puerto `5432`). Copia su URI PostgreSQL y configura `SUPABASE_DB_URL` en **Environment** de Render. El servidor creará las tablas automáticamente y habilitará RLS, sin políticas para las claves públicas/anon.
   Puedes reutilizar una base de datos existente de otras aplicaciones: Blazed X usa su esquema independiente `blazedx` con las tablas `licenses` y `resellers`, sin modificar las tablas de los demás esquemas.
6. La app usa `https://blazedx-license-api.onrender.com`, configurada en `ThreeOneOSFive/Info.plist` bajo la clave `LicenseAPIBaseURL`. Si cambias de servicio, actualiza esa clave antes de compilar la app.
7. Comprueba `https://TU-SERVICIO.onrender.com/health` y prueba una key temporal en el iPhone.

No incluyas el URI de PostgreSQL, las contraseñas ni los tokens en la app o en Git. La API y los bots corren en Render; la aplicación solo necesita la URL pública. La base de datos queda en Supabase y no se borra al reiniciarse Render. La expiración se cuenta desde la **creación** de la key, no desde su primera activación.

## Bot administrador

El bot owner solo acepta comandos de `TELEGRAM_ADMIN_IDS` en chat privado para las operaciones de revendedores. Los comandos de gestión te hacen preguntas paso a paso:

Al escribir `/start` aparecen botones **dentro del mensaje**: duraciones predefinidas, una opción para escribir cualquier cantidad de 1 a 365 días, y botones para agregar/bloquear revendedores, recargar saldos, consultar y administrar keys.

- `/newreseller` — pide usuario, contraseña (mínimo 8 caracteres) y saldo inicial
- `/credit` — pide usuario, contraseña y saldo adicional en USD
- `/blockreseller` — pide usuario y contraseña, y desactiva su acceso
- `/newkey 1d` hasta `/newkey 365d` — el owner genera sin descontar saldo
- `/resellers`
- `/resetkey KEY`
- `/bankey KEY`
- `/checkkey KEY`
- `/cancel` — cancela la operación de revendedores

## Bot de revendedores

El administrador crea las credenciales del revendedor. En el **otro bot de Telegram**, `/start` pide usuario y contraseña paso a paso; únicamente tras validarlos muestra el menú con botones para generar keys. Después puede usar:

- `/login usuario contraseña`
- `/balance`
- `/newkey 15d|20d|30d|40d`
- `/logout`

Todos los planes de revendedor (15, 20, 30 y 40 días) descuentan **$5 USD** por key. Si el saldo es inferior a $5, el bot impide generar y le muestra el contacto del owner `@blazed_x`. Se valida el bloqueo del revendedor en cada operación, incluso si ya había iniciado sesión.

**Seguridad:** Nunca compartas tokens de BotFather. La contraseña de revendedor se pide en un chat privado y se intenta borrar el mensaje que la contiene, pero Telegram no garantiza su eliminación de todos los dispositivos. Utiliza contraseñas únicas. El owner puede revisar `/resellers` para ver saldos y bloqueos.
