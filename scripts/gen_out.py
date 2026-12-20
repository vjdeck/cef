#!/usr/bin/env python3
"""Write CEF's Release GN args (from $GN_DEFINES) into out/<name> and run gn gen.

CEF's own hook (cef/tools/gclient_hook.py) always writes to out/Debug_GN_<cpu>
and out/Release_GN_<cpu>. Switching GN_DEFINES there would rewrite the official
build's args.gn and force a full rebuild, so the dev build gets its own out dir.

Usage: gen_out.py <chromium/src> <out-dir-name>
"""
import os
import subprocess
import sys

src_dir, out_name = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.join(src_dir, 'cef', 'tools'))

from file_util import make_dir, write_file_if_changed  # noqa: E402
from gn_args import GetAllPlatformConfigs, GetConfigFileContents  # noqa: E402

os.environ['GN_OUT_CONFIGS'] = 'Release_GN_arm64'
config = GetAllPlatformConfigs({})['Release_GN_arm64']

out_path = os.path.join(src_dir, 'out', out_name)
make_dir(out_path, False)
write_file_if_changed(os.path.join(out_path, 'args.gn'),
                      GetConfigFileContents(config))
subprocess.check_call(['gn', 'gen', os.path.join('out', out_name)], cwd=src_dir)
