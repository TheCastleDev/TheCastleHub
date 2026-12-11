# TheCastle's GamingHub

Hub central (macOS) de la colección **TheCastle’s GamingHub**: un conjunto de proyectos separados (cada uno con su propio repo) para jugar en Mac, con foco en Hackintosh Intel/NVK pero diseñado para convivir también con Apple Silicon.

## Proyectos de la colección

| Proyecto | Repo | Rol |
|---|---|---|
| **TheCastlesGamingHub** (este) | `TheCastleDev/TheCastlesGamingHub` | Hub/launcher: perfiles de juego, detección de herramientas, lanzamiento con MacProt y HUD. |
| **MacProt** | `TheCastleDev/MacProt` | Runtime tipo Proton (Wine + parches GE) usando NVK/NullMoth (sin MoltenVK). |
| **TheCastleHUD** | `TheCastleDev/TheCastleHUD` | HUD nativo para macOS (FPS/frametime/métricas) pensado para juegos/Wine/DXVK/Metal. |

> Repos separados a propósito (como crates/proyectos independientes): cada uno evoluciona y se versiona por su cuenta.

## Qué hace el Hub (v0.1)

- Detecta runtimes/herramientas de **MacProt** instalados.
- Detecta **TheCastleHUD** (app/bin) si está instalado.
- Gestiona perfiles de juego (ejecutable, prefijo, args, variables).
- Lanza juegos con el runtime de MacProt y variables útiles:
  - `VK_ICD_FILENAMES` / `VK_DRIVER_FILES` (NVK NullMoth)
  - `PROTON_ENABLE_HIDRAW=1` (mandos en macOS/Wine)
  - `DXVK_HUD` / `MTL_HUD_ENABLED` opcionales
  - hook/env para TheCastleHUD (cuando esté disponible)

## Compilar

```bash
./build.sh           # compila app + CLI en build/
./build.sh --install # instala en /Applications (pide contraseña)
```

## CLI

```bash
./build/thecastlegub status
./build/thecastlegub games
./build/thecastlegub launch <game-id>
```

## Seguridad / filosofía

- No modifica EFI, NVRAM, SIP, kexts ni drivers.
- No promete FPS; distingue “acelerado” de “nativo”.
- Configuración en `~/Library/Application Support/TheCastlesGamingHub/`.
