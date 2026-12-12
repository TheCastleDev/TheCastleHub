# TheCastleHub

Categorías: **Gaming** y **Otros**.

Hub nativo de macOS (SwiftUI) para gestionar **mis proyectos de gaming** de TheCastleDev — un “launcher” de proyectos (estilo colección), no un gestor para lanzar juegos.

## Qué hace

- Lista automáticamente los repos de GitHub de **TheCastleDev** que tengan el topic **`gaming`**.
- Muestra estado local (si el repo está clonado en tu Mac), descripción, lenguaje, topics y última actualización.
- Permite fijar proyectos, buscar, abrir en GitHub, abrir carpeta local, abrir Terminal y copiar el comando `git clone`.
- Guarda caché local para funcionar sin conexión.

## Proyectos (tag `gaming`)

Ejemplos actuales de la colección:
- **MacProt** — runtime tipo Proton (Wine + parches GE) con NVK/NullMoth para macOS.
- **TheCastleHUD** — HUD nativo para macOS (FPS/frametime/overlay).
- **TheCastleHub** — este hub.

Para que un repo aparezca, añádele el topic `gaming` en GitHub (y debe pertenecer a `TheCastleDev`).

## Compilar

```bash
./build.sh           # compila app + CLI en build/
./build.sh --install # instala en /Applications (pide contraseña)
```

## CLI

La CLI se llama **`thecastlehub`**:

```bash
./build/thecastlehub status
./build/thecastlehub projects
./build/thecastlehub refresh
./build/thecastlehub open MacProt
./build/thecastlehub clone TheCastleHUD
```

## Configuración / caché

- Config: `~/Library/Application Support/TheCastleHub/config.json`
- Caché de proyectos: `~/Library/Application Support/TheCastleHub/projects-cache.json`

## Nota

Este proyecto es el hub de la colección; cada proyecto (MacProt, TheCastleHUD, etc.) tiene su propio repositorio.
