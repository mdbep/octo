<p align="center">
  <img src="docs/icono.png" width="128" alt="Icono de Octo">
</p>

<h1 align="center">Octo</h1>

<p align="center">
  El monitor de actividad de tu Mac, con ocho brazos y en la barra de menús.
</p>

Octo mide ocho cosas de tu Mac y le da un brazo a cada una: CPU, GPU, memoria, temperatura, energía, red, disco y batería. Las ventosas se encienden desde la punta según el nivel, la piel cambia de color con el calor y los ojos te siguen por la pantalla. Se entiende de un vistazo y, si quieres el detalle, pulsas un brazo.

Está escrita en Swift con AppKit, SwiftUI y Metal, sin dependencias externas. No pide contraseña de administrador, no se conecta a internet y no guarda nada fuera de tu Mac.

<p align="center">
  <img src="docs/panel.png" width="760" alt="Panel de Octo con el Mac en calma y con mucha carga">
</p>

## Qué hace

**En la barra de menús**

- El icono ya es un medidor: cada pata del pulpo es una de las ocho medidas.
- Añade las que quieras y elige cómo se ve cada una: valor con etiqueta, número, gráfica, barra, anillo, núcleos o subida y bajada.
- Ordénalas arrastrando sobre una réplica de tu barra, con los datos de verdad.
- Cuatro combinaciones para empezar y tres formas de usar el color. Por defecto solo se colorea lo que pide atención.
- Pulsa cualquier medida y el panel se abre por ese brazo; vuelve a pulsar y se cierra.

<p align="center">
  <img src="docs/barra.png" width="526" alt="Combinaciones de la barra de menús, en calma y con carga">
</p>

<p align="center">
  <img src="docs/ajustes.png" width="480" alt="Editor de la barra de menús">
</p>

**En el panel**

- Una frase arriba te dice qué pasa: «Todo en calma», «Xcode está a tope», «Busca el cargador».
- Historial de 1 minuto, 10 minutos o 1 hora. Pasa el ratón por la curva para leer cualquier momento.
- CPU: carga de cada núcleo y velocidad de cada grupo.
- GPU: uso, vatios, velocidad, memoria y qué apps la están usando.
- Memoria: el mismo reparto que el Monitor de Actividad, con la presión y lo que hay en el disco.
- Temperatura: CPU, GPU, disco, Wi-Fi, batería y ventiladores.
- Energía: lo que gasta el Mac entero y cuánto se lleva cada app.
- Red, disco y batería: velocidad, totales, espacio libre, salud, ciclos y tiempo que queda.

**Quién tiene la culpa**

- Los procesos auxiliares cuentan con su app: las pestañas con el navegador, los `node` con quien los lanzó.
- También cuentan los procesos que nacen y mueren entre dos lecturas, como los de una compilación o unas pruebas, que en otros monitores no salen.
- Puedes cerrar una app desde la propia lista.

**Avisos**, si los activas: demasiado calor, memoria agotada o una app desbocada durante varios minutos.

<p align="center">
  <img src="docs/piel.png" width="760" alt="La piel del pulpo a distintas temperaturas">
</p>

## Teclado

| Acción | Tecla |
| --- | --- |
| Abrir o cerrar el panel desde cualquier app | ⌃⇧8 |
| Cambiar de brazo | ← → |
| Ir a un brazo | 1 a 8 |
| Ajustes | ⌘, |
| Cerrar | Esc |

## Lo que gasta

Un monitor no puede ser parte del problema. Medido con `--bench` en un MacBook Pro con M5 Max:

| | CPU | Memoria |
| --- | --- | --- |
| Solo la barra de menús | 0,2 a 0,3 % de un núcleo | 13 MB |
| Panel abierto y animado | 4 a 5 % de un núcleo | unos 210 MB |
| Panel cerrado otra vez | 0,2 % de un núcleo | 33 a 38 MB |

De la memoria del panel, unos 175 MB los reserva Metal en cuanto una app usa la GPU, y los devuelve al cerrarlo.

Para gastar tan poco, con el panel cerrado Octo solo lee a cada paso lo que se ve en la barra, solo redibuja el icono si cambia algo que se note, y se para del todo con la pantalla apagada.

## Requisitos

- macOS 14 o posterior. Está pensada para Apple Silicon y probada en un M5 Max con macOS 27; en otros chips puede faltar algún sensor, y en ese caso su brazo descansa.
- Para compilar: Xcode 26 o posterior, o sus herramientas de línea de comandos.

## Compilar

```bash
git clone https://github.com/mdbep/octo.git
```

```bash
cd octo
```

```bash
scripts/build-app.sh --install
```

El script compila, genera `dist/Octo.app` y `dist/Octo.dmg`, copia la app a `/Applications` y la abre. Sin `--install` solo compila y empaqueta.

Firma con la primera identidad «Apple Development» que encuentre en el llavero, o ad hoc si no hay ninguna. Para usar otra identidad:

```bash
SIGN_IDENTITY="Developer ID Application: Tu Nombre (XXXXXXXXXX)" scripts/build-app.sh
```

## Permisos

Ninguno para funcionar. Solo pide permiso de notificaciones si activas los avisos.

Las temperaturas, los ventiladores y las frecuencias se leen con interfaces de macOS que Apple no documenta (AppleSMC e IOReport), siempre en modo lectura. Por eso Octo no puede publicarse en la App Store y una versión futura de macOS podría cambiar alguna.

## Estructura

Todo el código está en `Sources/Octo`:

| Carpeta | Qué contiene |
| --- | --- |
| `Engine` | Sensores, historial, reparto por apps, la frase del panel y los avisos |
| `Bar` | Configuración y dibujo de la barra de menús |
| `Panel` | El pulpo (postura, sombreador y vista), las gráficas y el detalle de cada brazo |
| `Settings` | Ajustes y editor de la barra |
| `Check.swift`, `Bench.swift`, `Snapshot.swift` | Comprobaciones internas |

### Comprobaciones

```bash
swift test
```

El propio ejecutable tiene además tres modos. `--check` lee los sensores de tu Mac y mide lo que tarda, `--bench` abre la app de verdad y mide lo que gasta ella, y `--snapshot` dibuja cada pantalla con datos de ejemplo:

```bash
"$(swift build -c release --show-bin-path)/Octo" --check
```

```bash
"$(swift build -c release --show-bin-path)/Octo" --bench
```

```bash
"$(swift build -c release --show-bin-path)/Octo" --snapshot /tmp/octo
```

## Estado

Octo es un proyecto joven (versión 0.1.0). Lo que falta, por si quieres echar una mano:

- Probarlo en más Macs, sobre todo en los que no son Max y en los de sobremesa.
- Compilación notarizada para descargar sin avisos de macOS.
- La interfaz está solo en español.

## Licencia

[MIT](LICENSE).
