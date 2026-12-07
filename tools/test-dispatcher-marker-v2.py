#!/usr/bin/env python3
"""Real Sortify CLI against independent v4115 legacy and v2 marker vectors."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[1]
DOMAIN=ROOT/"module/bin/sortify-domain"
def sha(b): return hashlib.sha256(b).hexdigest()
def key(name,digest,targets):
    return sha(("\n".join(("SDD_SORTIFY_RELEASE_V2",name,digest,targets))+"\n").encode())
def body(name,digest,size,targets,remote,outcome):
    return ("\n".join(("schema=SDD_SORTIFY_RELEASE_V2","released=yes","authority=dispatcher","policy=v4115",
        "filename="+name,"sha256="+digest,"size="+str(size),"targets="+targets,"done_targets="+targets,
        "pending_targets=","remote_name="+remote,"identity_outcome="+outcome,"remote_sha_verified=yes"))+"\n").encode()

with tempfile.TemporaryDirectory(prefix="sortify-v2-fixture-") as tmp:
    root=Path(tmp); download=root/"download"; download.mkdir()
    legacy=root/"sortify-release"; legacy.mkdir(mode=0o700)
    v2=root/"sortify-release-v2"
    module=root/"module"; module.mkdir()
    env=dict(os.environ,DOWNLOADS=str(download),DEST_BASE=str(root/"sort"),MODULE_DIR=str(module),
        CONF_PATH=str(root/"absent.conf"),SORTIFY_DISPATCHER_RELEASE_DIR=str(legacy),
        SORTIFY_DISPATCHER_RUNTIME_DIR=str(root/"runtime"),SORTIFY_NTFY_MODE="off",SORTIFY_REMOTE_PROTECTED_RELEASE_MODE="marker_only")
    name="target-pi3__demo.sh"; alias="target-pi3__demo (1).sh"; other="target-pi4__demo.sh"
    data=b"synthetic fixture\n"; digest=sha(data); size=len(data)
    for n in (name,alias,other): (download/n).write_bytes(data)
    old=legacy/(digest+".env")
    legacy_body=f"released=yes\nauthority=dispatcher\nfilename='{name}'\nsha256={digest}\nsize={size}\npolicy=v4115\ntargets=' pi3'\ndone_targets=' pi3'\npending_targets=''\n"
    old.write_text(legacy_body); old.chmod(0o600)
    def run(label,n,ok):
        p=subprocess.run(["sh",str(DOMAIN),"--marker-status",str(download/n)],env=env,capture_output=True,text=True,timeout=20)
        assert p.returncode==0 and (("final_gate=PASS" in p.stdout.splitlines())==ok),(label,p.stdout,p.stderr)
        print("PASS",label)
    run("legacy exact",name,True)
    run("legacy SHA collision different route",other,False)
    run("legacy unproven alias",alias,False)
    old.write_text(legacy_body+"targets=' pi3'\n")
    run("legacy duplicate targets",name,False)
    old.write_text(legacy_body.replace("pending_targets=''\n",""))
    run("legacy missing pending field",name,False)
    old.write_text(legacy_body)
    v2.mkdir(mode=0o700)
    run("activation disallows legacy fallback",name,False)
    marker=v2/(key(name,digest,"pi3")+".env")
    good=body(name,digest,size,"pi3",name,"PASS_EXACT")
    marker.write_bytes(good); marker.chmod(0o600)
    run("v2 exact",name,True)
    run("v2 different target",other,False)
    run("v2 alias without grant",alias,False)
    aliasmark=v2/(key(alias,digest,"pi3")+".env")
    aliasmark.write_bytes(body(alias,digest,size,"pi3",name,"PASS_ALIAS_REUSED")); aliasmark.chmod(0o600)
    run("v2 verified alias",alias,True)
    for label,bad in (
        ("wrong size",body(name,digest,size+1,"pi3",name,"PASS_EXACT")),
        ("wrong policy",good.replace(b"policy=v4115",b"policy=v4114")),
        ("partial targets",good.replace(b"pending_targets=",b"pending_targets=pi3")),
        ("duplicate field",good+b"filename="+name.encode()+b"\n"),
        ("wrong remote name",body(name,digest,size,"pi3",other,"PASS_EXACT")),
        ("false alias outcome",body(name,digest,size,"pi3",name,"PASS_ALIAS_REUSED")),
        ("trailing bytes",good+b"\x00"),
    ):
        marker.write_bytes(bad); run("v2 "+label,name,False)
    marker.write_bytes(good); marker.chmod(0o644)
    run("v2 unsafe mode",name,False)
    marker.chmod(0o600)
    marker.unlink(); marker.symlink_to(old)
    run("v2 symlink",name,False)
    marker.unlink(); marker.write_bytes(good); marker.chmod(0o600)
    v2.chmod(0o755)
    run("v2 unsafe root mode",name,False)
    v2.chmod(0o700)
    # Actual sorting must obey the same gate, without SSH or notification.
    out=subprocess.run(["sh",str(DOMAIN),"--sort"],env=env,capture_output=True,text=True,timeout=25)
    assert out.returncode==0,(out.stdout,out.stderr)
    assert not (download/name).exists() and not (download/alias).exists()
    assert (download/other).read_bytes()==data
    print("PASS real sort keeps cross-target artifact")
    print("RESULT: SORTIFY_DISPATCHER_MARKER_V2_FIXTURES_PASS")
