# ML Kit (face detection and text recognition used by media_engine) finds its components at run
# time through registrar classes named in the manifest and created by reflection with a no-argument
# constructor. Without these rules R8 strips that constructor, no ML Kit client can be created, and
# every reference analysis fails with a NullPointerException in the release build.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-dontwarn com.google.mlkit.**
