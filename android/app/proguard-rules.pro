# TaskLens V1.0 ProGuard / R8 Rules
# 规范要求：禁止使用 -dontwarn ** 或 -dontwarn com.google.mlkit.** 掩盖依赖冲突。
# 本文件仅保留明确必需的规则。

-keepattributes *Annotation*

# google_mlkit_text_recognition 1.0.3 在插件 build.gradle 中将非拉丁脚本声明为 compileOnly 可选依赖，
# 但其 TextRecognizer.initialize() 的 when 分支静态引用了全部 5 种脚本 Options 类。
# TaskLens V1.0 仅接入 Latin（插件内置）与 Chinese（app/build.gradle.kts 显式引入），
# 不打包天城文/日文/韩文模型，因此仅对明确不使用的 3 个可选脚本类添加精确 -dontwarn。
# 严禁对 Chinese 或 Latin 添加 -dontwarn。
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder

# firebase-components 16.1.0 自带规则仅保留了类名，在 AGP 9.3.1 / R8 Full Mode 下会裁剪无参构造函数 <init>()，
# 导致 CommonComponentRegistrar / VisionCommonRegistrar / TextRegistrar 反射实例化失败，
# 使 MlKitContext.get(...) 返回 null 并触发 NullPointerException。
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}
