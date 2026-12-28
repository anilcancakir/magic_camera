# DetectorKind.isAvailable looks for these by name, so R8 must not rename them or
# fold them into another class. A rule for a class that is not there does nothing.
-keep class com.google.mlkit.vision.barcode.BarcodeScanning
-keep class com.google.mlkit.vision.label.defaults.ImageLabelerOptions
-keep class com.google.mlkit.vision.label.custom.CustomImageLabelerOptions
-keep class com.google.mlkit.vision.text.latin.TextRecognizerOptions

# ML Kit makes its own parts by name, with a constructor that its rules do not
# keep. From AGP 9 on R8 drops it, and every reader fails in a release build.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    void <init>();
}

# What CodeReader, LabelReader, ModelReader and TextReader name. Each is loaded only behind
# Library.isPresent, so an app may leave its library out.
-dontwarn com.google.android.gms.tasks.OnCompleteListener
-dontwarn com.google.android.gms.tasks.Task
-dontwarn com.google.mlkit.common.model.LocalModel
-dontwarn com.google.mlkit.common.model.LocalModel$Builder
-dontwarn com.google.mlkit.vision.barcode.BarcodeScanner
-dontwarn com.google.mlkit.vision.barcode.BarcodeScannerOptions
-dontwarn com.google.mlkit.vision.barcode.BarcodeScannerOptions$Builder
-dontwarn com.google.mlkit.vision.barcode.BarcodeScanning
-dontwarn com.google.mlkit.vision.barcode.common.Barcode
-dontwarn com.google.mlkit.vision.interfaces.Detector
-dontwarn com.google.mlkit.vision.label.ImageLabel
-dontwarn com.google.mlkit.vision.label.ImageLabeler
-dontwarn com.google.mlkit.vision.label.ImageLabelerOptionsBase
-dontwarn com.google.mlkit.vision.label.ImageLabelerOptionsBase$Builder
-dontwarn com.google.mlkit.vision.label.ImageLabeling
-dontwarn com.google.mlkit.vision.label.custom.CustomImageLabelerOptions
-dontwarn com.google.mlkit.vision.label.custom.CustomImageLabelerOptions$Builder
-dontwarn com.google.mlkit.vision.label.defaults.ImageLabelerOptions
-dontwarn com.google.mlkit.vision.label.defaults.ImageLabelerOptions$Builder
-dontwarn com.google.mlkit.vision.text.Text
-dontwarn com.google.mlkit.vision.text.Text$Line
-dontwarn com.google.mlkit.vision.text.Text$TextBlock
-dontwarn com.google.mlkit.vision.text.TextRecognition
-dontwarn com.google.mlkit.vision.text.TextRecognizer
-dontwarn com.google.mlkit.vision.text.TextRecognizerOptionsInterface
-dontwarn com.google.mlkit.vision.text.latin.TextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.latin.TextRecognizerOptions$Builder

# DetectorKind.isAvailable looks for GpuDelegate by name, and LiteRT's native half calls
# back into its classes by name, which its own rules do not all keep.
-keep class org.tensorflow.lite.** { *; }

# What ObjectReader names, loaded only behind DetectorKind.isAvailable.
-dontwarn org.tensorflow.lite.**
