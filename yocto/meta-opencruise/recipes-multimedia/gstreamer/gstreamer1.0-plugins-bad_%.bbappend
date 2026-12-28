# カメラ画面の録画(opencruise の src/camera/StudioRecorder)で使う H.264 エンコーダー。
#  openh264: CPU で動く openh264enc(どの機械でも使える。openh264 は meta-multimedia)
#  va      : VA-API の vah264enc(Intel の GPU で動く。ドライバーは intel-media-driver。build-os.sh が x86 実機のときに入れる)
#  fdkaac  : 録音の AAC(fdkaacenc)と、録画の再生の AAC(fdkaacdec)。fdk-aac は meta-multimedia(LICENSE_FLAGS は commercial)
PACKAGECONFIG:append = " openh264 va fdkaac"
