"""Synthetic anchor and isolation tests; not an upstream build or inference test."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import subprocess
import patch_loop4 as p

# Minimal fixtures deliberately contain just the anchors inspected in the
# pinned source. They do not purport to be complete upstream files.
FIXTURE = {
 p.REL[0]: '#define LLAMA_MAX_LAYERS  512\nstruct llama_hparams {\n    uint32_t n_layer_all;\n};\n',
 p.REL[1]: '''#include "models.h"
void llama_model_qwen35::load_arch_hparams(llama_model_loader & ml) {
}

void llama_model_qwen35::load_arch_tensors(llama_model_loader & ml) {
    for (int i = 0; i < n_layer; ++i) {
        load_block_trunk(i, trunk_flags);
    }
}
void graph_fixture() {
    const bool narrow_last = crop_before_nextn(inp_out_ids);
    for (int il = 0; il < n_layer; ++il) {
        res->t_layer_inp[il] = inpL;
        if (il == n_layer - 1 && crop_before_nextn(inp_out_ids)) {
        }
        cur = build_layer_ffn(attn_post_norm, il);
        // Input for next layer
        inpL = cur;
    }
}
''',
 p.REL[2]: '''void loader_fixture() {
    const int n_gpu_layers = this->n_gpu_layers();
        for (int i = 0; i < n_layer_all; ++i) {
            auto & layer = layers[i];

            // attention weight scales (per-tensor, shape {1})
        }
    ml.done_getting_tensors();
}
''',
 p.REL[3]: '''void ctx_fixture() {
    cparams.n_seq_max = std::max(1u, params.n_seq_max);
    // every sampler builds n_outputs_max_per_seq chains, see llm_graph_context::build_sampling
}
'''
}

class TransformTests(unittest.TestCase):
    def test_exact_four_files(self):
        new = p.transform(FIXTURE)
        self.assertEqual(set(new), set(p.REL))
        self.assertEqual(new[p.REL[1]].count('cur = ggml_scale(ctx0, cur, lab.strength);'),2)
        self.assertIn('const auto physical = layers;',new[p.REL[2]])
        self.assertIn('n_physical_trunk',new[p.REL[1]])
        self.assertIn('n_scale_layers',new[p.REL[2]])
        self.assertIn('graph_budget',new[p.REL[3]])
        self.assertIn('if (il == n_layer - 1 && crop_before_nextn(inp_out_ids))',new[p.REL[1]])
        self.assertIn('ggml_sub(ctx0, cur, base)',new[p.REL[1]])
    def test_missing_and_duplicate_anchor(self):
        for bad in ('', '    uint32_t n_layer_all;\n    uint32_t n_layer_all;'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                p.transform({**FIXTURE,p.REL[0]:'#define LLAMA_MAX_LAYERS  512\n'+bad})
    def test_reapply_rejected(self):
        with self.assertRaises(ValueError): p.transform(p.transform(FIXTURE))
    def test_schedule(self):
        phys = list(range(64)) + [None]*4
        for i in range(63,31,-1): phys[i+4] = phys[i]
        for i in range(4): phys[32+i] = phys[28+i]
        self.assertEqual(phys,list(range(32))+[28,29,30,31]+list(range(32,64)))
        self.assertEqual(len(set(phys)),64)
        self.assertEqual(sum(i%4==3 for i in phys),17)
        self.assertEqual(sum(i%4!=3 for i in phys),51)
        self.assertEqual(phys[-1],63)
    def test_git_apply_and_dry_run(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            subprocess.run(['git','init','-q',td],check=True)
            p.git(repo, 'config', 'core.autocrlf', 'false')
            for rel, text in FIXTURE.items():
                f = repo/rel; f.parent.mkdir(parents=True,exist_ok=True); f.write_bytes(text.encode())
            diff = p.make_diff(FIXTURE,p.transform(FIXTURE))
            p.git(repo,'apply','--check','--whitespace=error','-',data=diff)
            self.assertEqual({rel:(repo/rel).read_bytes().decode() for rel in FIXTURE},FIXTURE)
            p.git(repo,'apply','--whitespace=error','-',data=diff)
            self.assertEqual({rel:(repo/rel).read_bytes().decode() for rel in FIXTURE},p.transform(FIXTURE))
    def test_wrong_directory(self):
        with tempfile.TemporaryDirectory() as td:
            with self.assertRaises(ValueError): p.verify_repo(Path(td))
    def test_wrong_pin(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td).resolve(); repo=root/'.build-work'/'prism-src'; (repo/'.git').mkdir(parents=True)
            def fake_git(repo_,*args,**kw):
                if args[-1]=='--show-toplevel': return str(repo_).encode()
                return b'wrong-pin'
            with patch.object(p,'ROOT',root),patch.object(p,'git',side_effect=fake_git):
                with self.assertRaisesRegex(ValueError,'pinned revision'): p.verify_repo(repo)
    def test_link_refused(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td); f=root/'source'; f.write_text('x'); link=root/'link'
            try: link.hardlink_to(f)
            except OSError as e: self.skipTest(str(e))
            with self.assertRaisesRegex(ValueError,'Hard-linked'): p.checked_path(link)
    def test_symlink_refused(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td); f=root/'source'; f.write_text('x'); link=root/'link'
            try: link.symlink_to(f)
            except OSError as e: self.skipTest(str(e))
            with self.assertRaisesRegex(ValueError,'symlink'): p.checked_path(link)

if __name__=='__main__': unittest.main()
