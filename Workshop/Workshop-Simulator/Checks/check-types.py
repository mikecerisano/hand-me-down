from pathlib import Path
import subprocess as sp,sys
target='WorkshopUITests' if 'WorkshopUITests' in sys.argv else 'SnapshotDrawer'
obj=Path('Build/Build/Intermediates.noindex/SnapshotDrawer.build/Debug-iphonesimulator')/(target+'.build')/'Objects-normal/arm64'
sdk=sp.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
files=set(Path(f) for f in (obj/(target+'.SwiftFileList')).read_text().splitlines())
if target=='SnapshotDrawer':files.update(p.absolute() for p in Path('App/SnapshotDrawer/Workshop').glob('*.swift'))
cmd=['/usr/bin/nice','-n','18','xcrun','swiftc','-frontend','-typecheck','-sdk',sdk,'-target','arm64-apple-ios27.3-simulator','-swift-version','6','-module-name',target,'-D','DEBUG','-D','HANDMEDOWN_CAMERA_BETA','-disable-implicit-swift-modules','-Xcc','-fno-implicit-modules','-explicit-swift-module-map-file',str(obj/(target+'-dependencies-1.json'))]
import shlex
flags=shlex.split(sp.check_output(['xcrun','swiftc','-sdk',sdk,'-target','arm64-apple-ios27.3-simulator','-driver-print-jobs','-typecheck','App/SnapshotDrawer/Workshop/WorkshopCapture.swift'],text=True))
for i,x in enumerate(flags):
 if x in ('-external-plugin-path','-plugin-path','-in-process-plugin-server-path'):cmd+=flags[i:i+2]
for file in sorted(files):
 if file.stem in sys.argv[1:]:cmd+=['-primary-file']
 cmd+=[str(file)]
assert '-primary-file' in cmd
exit(sp.run(cmd,timeout=5).returncode)
