[app]
title = DSynth
package.name = dsynth
package.domain = org.dsynth
source.dir = .
source.include_exts = py
version = 0.1
requirements = python3,kivy==2.3.1,numpy,pyyaml,pyjnius,android
orientation = landscape
android.permissions = READ_EXTERNAL_STORAGE,WRITE_EXTERNAL_STORAGE,MANAGE_EXTERNAL_STORAGE
android.api = 35
android.minapi = 24
android.archs = arm64-v8a
android.accept_sdk_license = True
p4a.branch = v2024.01.21
