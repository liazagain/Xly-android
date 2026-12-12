# ---------------------------------------------------------------
# Reglas de R8 para la versión release de Xly
#
# La versión release encoge y ofusca el código (R8). yt-dlp
# (youtubedl-android) usa Jackson, que trabaja con reflexión, y sus
# propias reglas NO se aplican a quien usa la librería. Sin estas líneas
# R8 borra o renombra clases (por eso salía "bi") y YoutubeDL falla
# al iniciarse con java.lang.ExceptionInInitializerError.
# ---------------------------------------------------------------

# yt-dlp y ffmpeg para Android (las mismas reglas que trae la librería)
-keep class com.yausername.** { *; }
-keep class org.apache.commons.compress.archivers.zip.** { *; }

# Jackson (lee el JSON de yt-dlp y la API de GitHub al actualizar)
-keep class com.fasterxml.jackson.** { *; }
-keepnames class com.fasterxml.jackson.** { *; }
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod

# Clases que Jackson menciona pero que no existen en Android
-dontwarn java.beans.**
-dontwarn org.w3c.dom.bootstrap.**
-dontwarn com.fasterxml.jackson.databind.**
-dontwarn org.apache.commons.compress.**
-dontwarn org.tukaani.xz.**
-dontwarn com.github.luben.zstd.**
-dontwarn org.brotli.dec.**
