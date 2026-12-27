"""Test the offline worksheet in isolation. No browser profile or real records."""

import csv
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

if __package__:
    from . import build_stationdesk_review as review
    from . import record_stationdesk_source as sources
else:
    import build_stationdesk_review as review
    import record_stationdesk_source as sources


class TestRecord(unittest.TestCase):
    def setUp(self):
        self.pins = {"client": "1" * 64, "server": "2" * 64}
        self.record = {
            "StudioManifest": self.pins["client"],
            "ImageVersion": "Stage18-StationDesk-4.1-" + "1" * 16,
            "SHA256": "3" * 64,
        }

    def test_map(self):
        tests = review.requirements()
        self.assertEqual(len(tests), 120)
        self.assertEqual(len(set(row["id"] for row in tests)), 120)
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "Incomplete.md"
            path.write_text(review.DELIVERY.read_text(encoding="utf-8").replace("| R04 |", "| X04 |"),
                            encoding="utf-8")
            with self.assertRaises(ValueError):
                review.requirements(path)

    def test_mismatch(self):
        for key in ("SHA256", "ImageVersion", "StudioManifest"):
            with self.assertRaises(ValueError):
                review.render(self.pins, dict(self.record, **{key: "wrong"}))

    def test_fix15_default_record(self):
        release = "E50945E82421A144C152A4EA16093A3E140F3F13C01374C840CE7A317164F19F"
        sheet = review.render(self.pins, self.record)
        self.assertIn("StationDesk 4.1 RC12 Fix 15", sheet)
        self.assertIn(release, sheet)
        self.assertIn("Unsigned rehearsal", sheet)
        with self.assertRaises(ValueError):
            review.render(self.pins, self.record, signed_thumbprint="A" * 40)
        with self.assertRaises(ValueError):
            review.render(self.pins, self.record, release="7" * 64)

    def test_unapproved_pair(self):
        with tempfile.TemporaryDirectory() as temp:
            apps = Path(temp)
            data = json.dumps({"Applications": [
                {"Role": "Client", "Version": "4.1.0", "Signed": False, "Signer": ""}
            ]}).encode()
            (apps / "Release.json").write_bytes(data)
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                sources.source_records(apps)
            with self.assertRaisesRegex(ValueError, "unsigned release"):
                review.applications(apps, review.digest(data))
            with self.assertRaisesRegex(ValueError, "unexpected signing state"):
                review.applications(apps, review.digest(data), signed_thumbprint="A" * 40)

    def test_signed_pair_requires_verified_publisher_and_matching_files(self):
        with tempfile.TemporaryDirectory() as temp:
            apps = Path(temp)
            signer = "A" * 40
            records = []
            for role in ("Client", "Server"):
                (apps / role).mkdir()
                record = dict(Role=role, Version="4.1.0", Signed=True, Signer=signer)
                for path, key in [(apps / (role + ".zip"), "ArchiveSHA256"),
                                  (apps / role / "SHA256SUMS.txt", "ManifestSHA256"),
                                  (apps / role / "Payload.sha256", "PayloadSHA256")]:
                    data = (role + key).encode()
                    path.write_bytes(data)
                    record[key] = review.digest(data)
                records.append(record)
            data = json.dumps({"Applications": records}).encode()
            receipt = apps / "Release.json"
            receipt.write_bytes(data)
            pin = review.digest(data)
            with patch.object(review, "validate_publisher", side_effect=ValueError("Untrusted")) as verify:
                with self.assertRaisesRegex(ValueError, "Untrusted"):
                    review.applications(apps, pin, signed_thumbprint=signer)
                verify.assert_called_once_with(apps, pin, signer)
            with patch.object(review, "validate_publisher", side_effect=lambda *_: receipt.write_bytes(b"changed")):
                with self.assertRaisesRegex(ValueError, "changed during publisher verification"):
                    review.applications(apps, pin, signed_thumbprint=signer)
            receipt.write_bytes(data)
            (apps / "Server" / "Payload.sha256").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Mismatch for Server PayloadSHA256"):
                review.applications(apps, pin, signed_thumbprint=signer)

    def test_sheet(self):
        html = review.render(self.pins, self.record)
        self.assertNotIn("@@", html)
        self.assertIn("connect-src 'none'", html)
        self.assertNotRegex(html, r"<(?:img|script|link|iframe|form)\s")
        self.assertNotIn("</script>", review.serialize({"detail": "</script>"}))
        self.assertNotIn("innerHTML", html)
        self.assertNotIn("fetch(", html)

    @unittest.skipUnless(shutil.which("node"), "Node.js is required for interaction tests")
    def test_interactions(self):
        html = review.render(self.pins, self.record)
        script, = re.findall(r"<script>(.*?)</script>", html, re.DOTALL)
        # Minimal DOM for the worksheet's own handlers. It tests state transitions,
        # not actual layout, printer settings or browser-managed downloads.
        start = r"""
const assert=require('node:assert/strict');
const byId=new Map(), byLabel=new Map(), memory=new Map();
class Item {
  constructor(tag){this.tagName=tag;this.children=[];this.style={};this.dataset={};this.value=''}
  append(...c){this.children.push(...c)}
  set id(v){byId.set(v,this);this._id=v}
  get id(){return this._id}
  setAttribute(n,v){if(n==='aria-label')byLabel.set(v,this);this[n]=v}
  replaceChildren(...c){this.children=c}
  focus(){}
}
const document={
  createElement:tag=>new Item(tag),
  getElementById:id=>{if(!byId.has(id))throw Error('Missing element '+id);return byId.get(id)},
  querySelectorAll:()=>[]
};
for(const name of IDS){const x=new Item('fixture'); x.id=name}
const localStorage={getItem:k=>memory.get(k),setItem:(k,v)=>memory.set(k,v)};
const alert=()=>{};let allow=false;const confirm=()=>allow;
"""
        ids = re.findall(' id="([^"]+)"', html.split("<script>")[0])
        self.assertEqual(len(ids), len(set(ids)))
        end = r"""
const choose=(elm,v)=>{elm.value=v;elm.onchange()};
const typeText=(elm,v)=>{elm.value=v;elm.oninput()};
assert.equal(tests.length,120);assert.equal(caseCards.size,120);
assert.equal(score().counts['Not verified'],120);
assert.equal(activeSeats().length,10);assert.equal($('build').readOnly,true);
const fresh=structuredClone(run);
$('reviewDecisions').onclick();
assert.equal($('stage').value,'Decision');
assert.deepEqual(run,fresh);
assert.equal($('steamModel').value,'');
for (const id of organizer)assert.equal($('ref'+id).value,'');
$('clear').onclick();
const a=caseCards.get('G11').select;
choose(a,'Pass');assert.equal(a.value,'Not verified');
typeText($('tester'),'Op1');choose(a,'Pass');assert.equal(a.value,'Not verified');
typeText($('noteG11'),'test identity reviewed');choose(a,'Pass');assert.equal(a.value,'Not verified');
const approve=id=>{typeText($('ref'+id),'record '+id);choose($('choice'+id),'Approved')};
const decision=$('choiceG11');
for (const id of organizer)assert.equal($('choice'+id).value,'Open');
choose(decision,'Approved');assert.equal(decision.value,'Open');
typeText($('refG11'),'record G11');choose(decision,'Approved');assert.equal(decision.value,'Open');
allow=true;choose(decision,'Declined');choose(a,'Pass');assert.equal(score().counts.Pass,0);
assert.equal(run.cases.G11.ruling.choice,'Declined');
assert.equal(run.cases.G11.ruling.by,'Op1');
assert.deepEqual(validate(JSON.parse(memory.get(key))),run);
choose(decision,'Approved');assert.equal(score().counts.Pass,0);
assert.equal($('choiceG10').value,'Open');
choose(a,'Pass');assert.equal(score().counts.Pass,1);
typeText($('refG11'),'revised record');assert.equal(decision.value,'Open');
assert.equal(score().counts.Pass,0);assert.equal(run.cases.G11.ruling,undefined);
choose(decision,'Approved');choose(a,'Pass');assert.equal(score().counts.Pass,1);
assert.equal(run.cases.G11.decisionVerified,true);
const badDecision=JSON.parse(memory.get(key));delete badDecision.cases.G11.decisionVerified;
assert.throws(()=>validate(badDecision));
typeText($('noteG11'),'amended evidence');assert.equal(score().counts.Pass,0);
assert.equal(run.cases.G11.decisionVerified,undefined);
$('decisions').onclick();
assert.equal(caseCards.get('M01').a.hidden,true);
for(const id of ['T01','G04','G05','G10','G11','R09'])assert.equal(caseCards.get(id).a.hidden,false);
clearFilters();
const sign=caseCards.get('T01').select;
assert.equal($('steamModel').value,'');
typeText($('noteT01'),'approval reference for test only');choose(sign,'Pass');
assert.equal(sign.value,states[0]);
for(const mode of models){
 choose($('steamModel'),mode);assert.equal(sign.value,states[0]);
 assert.equal($('refT01').value,'');assert.equal($('choiceT01').value,'Open');
 choose(sign,'Pass');assert.equal(sign.value,states[0]);approve('T01');
 assert.equal(score().counts.Pass,0);
 choose(sign,'Pass');assert.equal(score().counts.Pass,1);
 assert.ok(csv().split('\r\n').find(row=>row.includes('"T01"')).includes('"'+mode+'","Yes","Approved","record T01"'));
 const check=JSON.parse(memory.get(key));assert.deepEqual(validate(check),run);
 delete check.cases.T01.model;assert.throws(()=>validate(check));
 check.cases.T01.model='unrecognized';assert.throws(()=>validate(check))
}
choose($('steamModel'),'');assert.equal(score().counts.Pass,0);
assert.deepEqual(validate(JSON.parse(memory.get(key))),run);
const b=byLabel.get('PC-01 Boot'), f=byLabel.get('PC-01 Devices'), log=byLabel.get('PC-01 evidence');
choose(b,'Pass');assert.equal(b.value,'Not verified');
typeText(log,'fixture model and test log');choose(b,'Pass');
typeText($('tester'),'Op2');choose(f,'Fail');
assert.equal(run.seats['PC-01'].cells.Boot.by,'Op1');
assert.equal(run.seats['PC-01'].cells.Devices.by,'Op2');
assert.equal(score().stops,1);
const copy=()=>JSON.parse(memory.get(key));
assert.deepEqual(validate(copy()),run);
for(const field of ['build','receipt','image','sheet','version','count']){
 const v=copy();v[field]='foreign';assert.throws(()=>validate(v))
}
for(const field of ['at','by','state']){
 const v=copy();v.seats['PC-01'].cells.Boot[field]='';assert.throws(()=>validate(v))
}
const wrong=copy();wrong.cases.XX7=wrong.cases.G11;assert.throws(()=>validate(wrong));
typeText(log,'corrected');assert.equal(b.value,states[0]);assert.equal(f.value,'Fail');
for (const token of ['=','-','+','@','\uFF1D','\uFF20','\uFF0B','\uFF0D']){
 typeText($('noteG11'),'\t\u200b'+token+'unsafe, "quote"');
 const note=csv().split('\r\n').find(r=>r.includes('"G11"'));
 assert.ok(note.includes('"\x27  '+token+'unsafe, ""quote""\x22'))
}
assert.equal(csv().split('\r\n').length,211);
choose($('count'),'15');assert.equal(activeSeats().length,15);
assert.equal(csv().split('\r\n').length,256);
typeText($('search'),'G12');assert.ok(caseCards.get('M01').a.hidden);
assert.equal(caseCards.get('G12').a.hidden,false);
clearFilters();assert.equal(caseCards.get('M01').a.hidden,false);
for(const t of tests)run.cases[t.id]={note:'test',state:'Pass',at:new Date().toISOString(),by:'QA'};
for(const id of activeSeats()){
 const x=person();x.note='hardware';
 for(const f of Object.keys(fields))x.cells[f]={state:'Pass',at:new Date().toISOString(),by:'QA'};
 run.seats[id]=x;
}
assert.equal(score().complete,15);assert.equal(score().ready,false);
assert.throws(()=>validate(JSON.parse(JSON.stringify(run))));
display();allow=true;choose(caseCards.get('M01').select,'Pass');
assert.equal(score().ready,false);
const review=caseCards.get('R09').select;
choose(review,'Pass');assert.equal(review.value,'Not verified');
for(const id of organizer){
 if(id==='T01')choose($('steamModel'),models[0]);
 approve(id);choose(caseCards.get(id).select,'Pass')
}
assert.equal(score().ready,false);choose(review,'Pass');
assert.equal(score().ready,true);
assert.equal(run.cases.M01.policyVerified,true);
assert.deepEqual(validate(JSON.parse(JSON.stringify(run))),run);
choose($('choiceG05'),'Open');assert.equal(score().ready,false);
assert.equal(review.value,states[0]);assert.equal(code('G05').state,states[0]);
assert.equal(code('G10').state,'Pass');assert.equal(code('G11').ruling.choice,'Approved');
assert.deepEqual(validate(JSON.parse(memory.get(key))),run);
approve('G05');choose(caseCards.get('G05').select,'Pass');choose(review,'Pass');
assert.equal(score().ready,true);
typeText(byLabel.get('PC-09 evidence'),'changed test hardware');
assert.equal(review.value,states[0]);assert.equal(score().ready,false);
$('reset').onclick();assert.equal(score().complete,0);
for(const id of organizer)assert.equal($('choice'+id).value,'Open');
assert.equal(score().counts['Not verified'],120);assert.equal(run.build,candidate.id);
"""
        run = subprocess.run(
            ["node", "-"], input=start.replace("IDS", review.serialize(ids)) + script + end,
            capture_output=True, encoding="utf-8", timeout=15, check=False,
        )
        self.assertEqual(run.returncode, 0, run.stderr[-1600:])


@unittest.skipUnless(shutil.which("node"), "Worksheet data tests require Node.js with structuredClone")
class WorksheetTest(unittest.TestCase):
    """Run only the worksheet data functions. Never read or save a browser record."""

    def evaluate(self, checks):
        text = review.TEMPLATE.read_text(encoding="utf-8-sig")
        items = review.requirements()
        self.assertEqual(len(items), 120)
        tests = [{key: row[key] for key in ("id", "name", "stage")} for row in items]
        parts = [
            "'use strict'; const assert = require('node:assert/strict');",
            "const tests=" + json.dumps(tests) + ";",
            "const candidate={id:'fixture',release:'apps',wim:'image',sheet:'sheet',blocked:true};",
            text[text.index("const groups="):text.index("let run=empty()")],
            "let run=empty();",
            text[text.index("function code("):text.index("function headline(")],
            text[text.index("function csv("):text.index("for(let n=10;")],
            checks,
        ]
        proc = subprocess.run([shutil.which("node"), "--input-type=commonjs", "-"],
                              input="\n".join(parts).encode(), capture_output=True, timeout=20)
        self.assertEqual(proc.returncode, 0, proc.stderr.decode(errors="replace"))
        return proc.stdout.decode("utf-8-sig")

    def test_new_run_starts_without_an_organizer_or_prior_decisions(self):
        self.evaluate(r"""
const at='2025-01-02T18:00:00.000Z';
run.tester='QA';
run.cases.G04={...rec(),ref:'site',ruling:{choice:'Declined',by:'AB',at}};
const prior=validate(JSON.parse(JSON.stringify(run)));
run=validate(empty());
assert.equal(run.tester,'');
assert.deepEqual(run.cases,{});
assert.equal(code('T01').model,undefined);
for(const id of organizer){
 assert.equal(approval(code(id)),'Open');
 assert.equal(code(id).ref,undefined);
 assert.equal(confirmed(code(id)),false);
}
assert.equal(score().counts['Not verified'],120);
assert.equal(score().ready,false);
assert.equal(run.cases.R09,undefined);
assert.deepEqual(run.seats,{});
assert.equal(approval(prior.cases.G04),'Declined');
""")

    def test_decisions_are_independent_and_import_needs_evidence(self):
        self.evaluate(r"""
const pending = ['T01','G04','G05','G10','G11','R09'];
assert.deepEqual(tests.filter(t=>t.stage==='Decision').map(t=>t.id).sort(),pending.slice().sort());
const stamp={state:'Pass',at:'2025-01-02T11:58:00.000Z',by:'QA'};
assert.equal(score().counts['Not verified'],120);
assert.equal(score().ready,false);
assert.equal(code('T01').model,undefined);
assert.deepEqual(models,['Individual player sign-in','Event accounts only','Flexible sign-in','Mixed by PC']);
run.count=15;
for (const item of tests) run.cases[item.id]={...stamp,note:'fixture'};
for (const id of activeSeats()) {
  const cells=Object.fromEntries(Object.keys(fields).map(f=>[f,{...stamp}]));
  run.seats[id]={note:'equipment fixture',cells};
}
assert.equal(score().complete,15);
assert.equal(score().ready,false);
for(const id of pending) run.cases[id].decisionVerified=true;
run.cases.M01.policyVerified=true;
for (const id of organizer){
 run.cases[id].ref='decision record';
 run.cases[id].ruling={choice:'Approved',by:stamp.by,at:stamp.at};
}
assert.equal(score().ready,false);
assert.throws(()=>validate(run));
for (const model of models) {
  run.cases.T01.model=model;
  run=validate(JSON.parse(JSON.stringify(run)));
  assert.equal(code('T01').model,model);
  assert.equal(score().ready,true);
  for(const id of pending) {
    delete run.cases[id].decisionVerified;
    assert.equal(score().ready,false);
    assert.throws(()=>validate(run));
    run.cases[id].decisionVerified=true;
  }
}
function reject(change) {
  const bad=structuredClone(run);change(bad);
  assert.throws(()=>validate(bad));
  assert.equal(score().ready,true);
}
for (const field of ['build','receipt','image','sheet']) reject(x=>x[field]='unrelated');
reject(x=>x.cases.T01.model='unsupported');
reject(x=>delete x.cases.M01.policyVerified);
for(const id of organizer) {
  reject(x=>delete x.cases[id].ruling);
  reject(x=>x.cases[id].ruling.choice='Declined');
  reject(x=>x.cases[id].ref=' ');
  reject(x=>x.cases[id].ruling.by=' ');
}
reject(x=>x.cases.R09.ref='unexpected');
reject(x=>x.cases.G04.note=' ');
reject(x=>x.cases.G10.by=' ');
reject(x=>x.cases.G11.at='2026-02-31T12:23:34.000Z');
reject(x=>x.seats['PC-15'].note='');
reject(x=>x.seats['PC-16']=x.seats['PC-01']);
reject(x=>x.seats['PC-01'].cells.Other=stamp);
delete run.seats['PC-15'].cells.Boot;
assert.throws(()=>validate(run));
delete run.cases.R09;
run=validate(run);
assert.equal(score().ready,false);
assert.equal(score().complete,14);
""")

    def test_export_preserves_sign_in_choice_and_station_scope(self):
        data = self.evaluate(r"""
const state={state:'Pass',by:'JD',at:'2025-01-03T01:00:00.000Z'};
run.cases.T01={...state,model:models[0],decisionVerified:true,note:'test, "quoted"\nsecond line'};
run.cases.T01.ruling={choice:'Approved',by:state.by,at:state.at};
run.cases.T01.ref='decision record';
run.cases.G11={...rec(),ref:'@declined',ruling:{choice:'Declined',by:'QA',at:state.at}};
run.cases.G04={...state,state:'Blocked',note:'\t=1+2'};
run.seats['PC-01']={cells:{Boot:state},note:'@ref'};
run.seats['PC-11']={cells:{Boot:state},note:'hidden'};
run=validate(run);
assert.equal(score().counts.Pass,1);
assert.equal(score().counts.Blocked,1);
assert.equal(score().ready,false);
assert.equal(run.seats['PC-11'].note,'hidden');
process.stdout.write(csv());
""")
        header, *rows = csv.reader(io.StringIO(data))
        self.assertEqual(len(header), 18)
        self.assertTrue(all(len(row) == len(header) for row in rows))
        cases = {row[2]: row for row in rows if row[1] != "Station"}
        self.assertEqual(len(cases), 120)
        self.assertEqual(cases["T01"][8], 'test, "quoted" second line')
        self.assertEqual(cases["T01"][12:16], ["Individual player sign-in", "Yes", "Approved", "decision record"])
        self.assertEqual(cases["G11"][-4:], ["Declined", "'@declined", "QA", "2025-01-03T01:00:00.000Z"])
        self.assertEqual(cases["G10"][14], "Open")
        self.assertEqual(cases["G04"][8], "' =1+2")
        for key in ("G04", "G05", "G10", "G11"):
            self.assertEqual(cases[key][13], "Open")
        seats = [row for row in rows if row[1] == "Station"]
        self.assertEqual({row[2] for row in seats}, {f"PC-{i:02}" for i in range(1, 11)})
        first = next(row for row in seats if row[2:4] == ["PC-01", "Boot"])
        self.assertEqual(first[5:9], ["Pass", "JD", "2025-01-03T01:00:00.000Z", "'@ref"])
        self.assertTrue(all(row[9:12] == ["apps", "image", "sheet"] for row in rows))


if __name__ == "__main__":
    unittest.main()
