# Android Auto (androidx.car.app:app:1.2.0, pulled in by Mapbox maps-androidauto)
# serializes and deserializes protocol models (AppInfo, HandshakeInfo,
# FailureResponse, SurfaceContainer, TemplateWrapper, NavigationTemplate,
# ActionStrip, Action, CarIcon, delegates, etc.) via reflection in Bundler,
# requiring each class's private no-arg constructor and fields to be preserved.
# Under R8 full mode, app:1.2.0's consumer proguard.txt only keeps IInterface
# subclasses and R8 strips those no-arg constructors, crashing Android Auto on
# the first Binder call.
-keep class androidx.car.app.** { *; }
-keep interface androidx.car.app.** { *; }
