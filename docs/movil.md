# PayFlow para Android y iOS

La app Flutter usa el mismo servicio de billetera que la web. Riverpod administra el cliente HTTP y su ciclo de vida. El cliente conserva la cookie en memoria, verifica el alias con la API antes de presentar el importe y guarda la orden pendiente en almacenamiento seguro antes de enviarla.

## Empezar en una Mac

Prepara Docker Desktop y Flutter 3.50.4. Para Android se requiere un emulador con API 24 o superior y el SDK de compilación de Flutter. Para iOS se necesita Xcode y un simulador con iOS 15 o superior.

**Terminal 1 · raíz de payflow-architect**

```bash
docker compose up -d --build --wait
```

**Terminal 2 · desde la raíz hasta la carpeta mobile**

```bash
cd mobile
flutter pub get
flutter devices
```

**En la carpeta mobile**, usa el identificador que devuelve `flutter devices`. El emulador de Android llega al host mediante 10.0.2.2.

```bash
flutter run -d emulator-5554 --dart-define=PAYFLOW_API=http://10.0.2.2:8080/api/
```

**En la misma carpeta, para el simulador iOS** abre el simulador y elige su identificador. Sustituye el valor de ejemplo.

```bash
open -a Simulator
flutter devices
flutter run -d ID_DEL_SIMULADOR --dart-define=PAYFLOW_API=http://127.0.0.1:8080/api/
```

La dirección de la API debe terminar en `/api/`. Un teléfono físico necesita acceso a un endpoint HTTPS de pruebas. El puerto de Compose se publica en el equipo local. Para un Android conectado por USB con depuración habilitada puedes usar `adb reverse tcp:8080 tcp:8080` y compilar en debug con el valor predeterminado de 127.0.0.1.

## Demostración con dos usuarios

1. Registra una cuenta por dispositivo. Una cuenta de prueba recibe S/ 1,000. Abre **Mi QR** en el receptor.
2. En el emisor, pulsa **Enviar** y **Escanear QR**. Autoriza la cámara o escribe el alias.
3. Escribe 27,60 y revisa el nombre que devuelve la API. Confirma el pago. Deben quedar S/ 972.40 y S/ 1,027.60. Actualiza la otra billetera.
4. En un dispositivo con sensor configurado, activa **Confirmar con biometría**. Autoriza el cambio y cancela el siguiente envío en el diálogo del sistema. Comprueba que el saldo no cambió. Repite y aprueba.
5. Para probar el reintento, registra una cuenta recuperable con contraseña. Si el cliente pierde la respuesta, la vista **Reintentar** conserva la clave. Al ingresar otra vez a la misma cuenta en el mismo dispositivo, vuelve a leer la orden guardada. La cuenta temporal de la demo no puede recuperarse tras cerrar la sesión.

El QR es una cadena de la forma `payflow://receive/diego`. Solo contiene el alias. Un enlace externo, un importe, parámetros adicionales o un intento de redirección se rechazan. La biometría es una confirmación local optativa por sesión. La identidad del servidor sigue dependiendo de la sesión y no se transmiten huellas ni imágenes de rostro.

## Verificación

En la carpeta `mobile`, con el backend en el puerto 8080, ejecuta lo siguiente.

```bash
flutter analyze
flutter test
dart tool/smoke.dart
```

La última prueba abre dos sesiones reales contra la API, interpreta un alias QR, envía dinero, repite la solicitud con la misma clave y compara los dos saldos. Para instalar las compilaciones de prueba, descarga los artefactos de [Mobile and Azure](https://github.com/GianSandoval5/payflow-architect/actions/workflows/native.yml). El APK está configurado para el emulador Android y el paquete iOS corresponde al simulador. Las compilaciones no están preparadas para distribución en tiendas.

## Instalar los artefactos de prueba

En la página de GitHub Actions elige una ejecución correcta de **Mobile and Azure**, inicia sesión en GitHub y descarga el artefacto de tu plataforma. Los archivos se conservan 14 días. Descomprime el ZIP de GitHub antes de seguir.

**Terminal nueva · carpeta donde descomprimiste el APK**, con el emulador Android iniciado y el backend funcionando en el puerto 8080 de tu Mac.

```bash
adb install -r app-debug.apk
```

**Terminal nueva · carpeta donde descomprimiste el artefacto de iOS**, con un simulador compatible iniciado en Xcode y el backend en el puerto 8080.

```bash
tar -xzf payflow-ios.tar.gz
xcrun simctl install booted Runner.app
xcrun simctl launch booted pe.payflow.wallet
```

El paquete interior de iOS conserva permisos de ejecución y la estructura de la aplicación. El simulador debe tener una arquitectura compatible con el runner de compilación. También puedes ejecutar la app desde el código fuente con Flutter.
