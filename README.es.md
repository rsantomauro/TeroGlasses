*Read this in [English](README.md).*

# TeroGlasses

Un asistente de voz para Ray-Ban Meta que corre casi todo on-device: wake word, transcripción y
síntesis de voz nunca salen del teléfono, y el modelo de lenguaje puede ser tanto un servidor
propio auto-alojado como Apple Intelligence, también on-device. Ningún audio ni texto pasa por
servidores de Meta ni de ningún otro tercero.

Nació de un problema concreto: Meta AI (el asistente que viene con los lentes) no está habilitado
en todas las regiones. TeroGlasses usa el [Meta Wearables Device Access Toolkit](https://github.com/facebook/meta-wearables-dat-ios)
— el SDK público que expone el hardware de los lentes a apps de terceros — para construir esa capa
de inteligencia por cuenta propia.

> Proyecto personal en desarrollo activo. Construido desde cero (no es un fork), aunque
> [OpenVision](https://github.com/rayl15/OpenVision) sirvió como referencia para entender qué partes del SDK
> de Meta funcionan bien y cuáles no.

## Cómo funciona

```
Decís "Hey Jarvis" + tu pregunta, hablándole a los lentes
  -> se detecta el wake word (on-device)
  -> se graba y transcribe tu comando (on-device)
  -> se lo pasa a un LLM (tu servidor Ollama, o Apple Intelligence on-device)
  -> la respuesta se sintetiza a voz (on-device)
  -> se escucha por el parlante de los lentes
```

Ningún paso de audio o transcripción depende de una API en la nube. El único punto donde el texto
sale del teléfono es, opcionalmente, hacia tu propio servidor Ollama — y esa opción es
intercambiable por un modelo 100% local (Apple Intelligence) sin tocar el resto de la app.

## Funcionalidades

- **Wake word** ("Hey Jarvis") con feedback: un sonido de confirmación por el parlante de los
  lentes y un indicador visual pulsante en la app.
- **Transcripción on-device** con Parakeet TDT (NVIDIA), optimizada para baja latencia.
- **LLM intercambiable**: un servidor Ollama propio (self-hosted, por ejemplo sobre WireGuard) o
  Apple Intelligence corriendo enteramente en el teléfono — se elige desde Configuración.
- **Respuestas pensadas para hablarse**: el modelo recibe instrucciones para responder en oraciones
  cortas y sin markdown/emoji/tablas, ya que la respuesta se lee en voz alta, no se muestra.
- **Voz de respuesta on-device** con Kokoro-82M (vía MLX), sin depender de un servicio de TTS en la
  nube.
- **Cuidado de la batería de los lentes**: opción de usar el micrófono del teléfono en vez del de
  los lentes mientras se espera el wake word, para no mantener el Bluetooth transmitiendo audio
  todo el tiempo.
- **Cámara** (registro y streaming vía DAT) — integrada a nivel de SDK; el uso conjunto con el LLM
  para preguntas sobre lo que ven los lentes todavía no está implementado.

## Requisitos

- Ray-Ban Meta (o Ray-Ban Display) emparejables con la app Meta AI.
- iPhone con iOS 18 o superior (iOS 26+ si querés usar Apple Intelligence como proveedor de LLM).
- Mac con Xcode 15 o superior, y [XcodeGen](https://github.com/yonaskolb/XcodeGen) instalado
  (`brew install xcodegen`).
- Cuenta en el [Meta Developer Center](https://developers.meta.com/) con un proyecto de Wearables
  creado (para obtener `META_APP_ID` y `CLIENT_TOKEN`).
- (Opcional) Un servidor con [Ollama](https://ollama.com/) corriendo, con un modelo instalado (por
  ejemplo `qwen3:4b`), accesible desde el teléfono — vía red local o VPN.

## Instalación

```bash
git clone <este-repo>
cd TeroGlasses
cp Config.xcconfig.example Config.xcconfig
```

Editá `Config.xcconfig` con tus propios valores (Team ID de Apple, bundle identifier, y las
credenciales del Meta Developer Center — el archivo tiene comentarios explicando cada campo). Nunca
se commitea: está en `.gitignore`.

```bash
xcodegen generate
open TeroGlasses.xcodeproj
```

Compilá y corré en un iPhone físico (el simulador no tiene Bluetooth, así que no puede emparejar
con los lentes). La primera build va a tardar más de lo normal: Xcode tiene que descargar las
dependencias de Swift Package Manager, incluyendo MLX.

## Uso

1. **Emparejá los lentes**: Configuración → Registration → "Register with Meta AI", seguí el flujo
   en la app de Meta AI para autorizar TeroGlasses.
2. **Elegí un proveedor de IA**: Configuración → AI Provider → Ollama (poné la URL de tu servidor y
   el modelo, y tocá "Test connection") o Apple Intelligence (tocá "Test availability").
3. **Descargá el modelo de voz**: Configuración → Voice reply (Kokoro) → "Download voice model"
   (~600MB, una sola vez; después la síntesis de voz funciona sin conexión).
4. **Activá la escucha**: en la pantalla principal, el toggle "Listening for Hey Jarvis". Elegí
   también si preferís que escuche por el micrófono de los lentes (manos libres, pero gasta más
   batería de los lentes) o el del teléfono.
5. **Hablá**: decí "Hey Jarvis" seguido de tu pregunta. El punto de estado en pantalla indica en
   qué paso está (escuchando, grabando, transcribiendo, pensando, hablando).

## Estructura del proyecto

Para el detalle técnico completo — arquitectura, decisiones de diseño, y las trampas conocidas del
build (dependencias vendorizadas, versión mínima de iOS, etc.) — ver [`AGENTS.md`](AGENTS.md).

```
TeroGlasses/
  App/            Punto de entrada de la app
  Managers/        Emparejamiento con los lentes, sesión de audio, configuración
  Voice/           Wake word, grabación, transcripción (ConversationEngine)
  LLM/             Cliente de LLM (protocolo intercambiable: Ollama / Apple Intelligence)
  TTS/             Síntesis de voz on-device (Kokoro)
  Views/           Pantalla principal y Configuración
Vendor/            Dependencias de SPM vendorizadas (ver AGENTS.md para el porqué de cada una)
```

## Estado y próximos pasos

- Hoy la escucha se corta si el teléfono se bloquea (limitación de iOS sobre captura de audio en
  segundo plano).
- Falta conectar la cámara con el LLM para preguntas sobre lo que ven los lentes.
- Próxima prueba: conectar con un LLM interno de trabajo para consultas por voz sobre datos propios
  (mismo mecanismo que Ollama/Apple Intelligence, un `LLMClient` más).

## Créditos

- [Meta Wearables Device Access Toolkit](https://github.com/facebook/meta-wearables-dat-ios) —
  SDK oficial de acceso a los lentes.
- [Parakeet TDT](https://github.com/mweinbach/parakeet-coreml-swift) — transcripción on-device.
- [Kokoro TTS para Swift](https://github.com/mlalma/kokoro-ios) — síntesis de voz on-device.
- [OpenVision](https://github.com/rayl15/OpenVision) — referencia de comportamiento del SDK de
  Meta durante la investigación inicial (no es una dependencia ni una base de código de este
  proyecto).

## Licencia

[GPL-3.0](LICENSE). Las dependencias vendorizadas mantienen su propia licencia (Parakeet TDT:
Apache 2.0, Kokoro: MIT) — ambas compatibles con GPLv3.
