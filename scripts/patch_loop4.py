#!/usr/bin/env python3
"""Pinned, fail-closed source transform. Dry run by default; apply on hosted CI only."""
import argparse
import difflib
import os
from pathlib import Path
import stat
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PIN = 'cefef7c9d1415814ef2d00ca721ee1b8a6984d55'
ORIGIN = 'https://github.com/PrismML-Eng/llama.cpp.git'
REL = ('src/llama-hparams.h', 'src/models/qwen35.cpp', 'src/llama-model.cpp', 'src/llama-context.cpp')
FIELDS = ('n_head_arr', 'n_head_kv_arr', 'n_ff_arr', 'n_ff_exp_arr',
          'n_expert_used_arr', 'is_recr_impl', 'is_swa_impl', 'rope_pattern')

def git(repo, *args, data=None):
    return subprocess.run(['git', '-C', str(repo), *args], input=data,
                          check=True, stdout=subprocess.PIPE).stdout

def replace_once(text, old, new, desc):
    count = text.count(old)
    if count != 1:
        raise ValueError(f'{desc}: expected one anchor; got {count}')
    return text.replace(old, new, 1)

def transform(original):
    if set(original) != set(REL):
        raise ValueError('Unexpected source file set')
    h, q, m, c = (original[p] for p in REL)
    if any('bonsai_lab' in s or 'bonsai_loop4' in s for s in original.values()):
        raise ValueError('Already patched')
    plan_code = (ROOT / 'scripts/loop_plan.inc').read_text(encoding='utf-8')
    diag_code = (ROOT / 'diagnostics-package/runtime/bonsai_diag.hpp').read_text(encoding='utf-8')
    if not diag_code.startswith('#pragma once\n'):
        raise ValueError('D1 header envelope changed')
    plan_code += '\n' + diag_code.removeprefix('#pragma once\n')
    h = replace_once(h, '#define LLAMA_MAX_LAYERS  512\n', '#define LLAMA_MAX_LAYERS  512\n\n'+plan_code+'\n', 'plan parser')
    h = replace_once(h, '    uint32_t n_layer_all;', '''    uint32_t n_layer_all;
    bonsai_lab::plan bonsai_plan{};
    void bonsai_copy_metadata(int dst, const llama_hparams & original, int src) {
'''+''.join(f'        {f}[dst] = original.{f}[src];\n' for f in FIELDS)+'''    }''', 'hparams')
    q = replace_once(q, '#include "models.h"', '#include "models.h"\n#include <cstdlib>\n#include <cstring>\n#include <stdexcept>', 'headers')
    q = replace_once(q, '\n}\n\nvoid llama_model_qwen35::load_arch_tensors', '''
    const char * wire = std::getenv("BONSAI_LOOP_PLAN");
    const char * legacy = std::getenv("BONSAI_LOOP4");
    if (wire && legacy) throw std::runtime_error("Conflicting Bonsai loop settings");
    std::string config = wire ? wire : "";
    if (legacy) {
        if (std::strcmp(legacy, "0.125") != 0 && std::strcmp(legacy, "0") != 0)
            throw std::runtime_error("BONSAI_LOOP4 must be 0.125 or 0");
        config = std::string("28:31:R:1,") + legacy + ":0";
    }
    if (!config.empty()) {
        if (bonsai_diag::level() >= 2) bonsai_diag::stage("model_load", "");
        if (hparams.n_layer_all != 64 || hparams.n_layer_nextn != 0 ||
            hparams.n_layer_decision != 0 || hparams.n_expert != 0 ||
            ml.ftype != LLAMA_FTYPE_MOSTLY_PTQ1_0 ||
            hparams.n_layer_kv_from_start >= 0 || hparams.router_layer >= 0) {
            throw std::runtime_error("Loop Lab requires original dense 64-layer PTQ1_0 without MTP");
        }
        for (int i = 0; i < 64; ++i) {
            if (hparams.is_recr(i) != (i % 4 != 3) || hparams.is_swa(i))
                throw std::runtime_error("Loop Lab unexpected DeltaNet/full-attention pattern");
        }
        hparams.bonsai_plan = bonsai_lab::parse(config);
        const auto original = hparams;
        // Physical slots stay intact until weight registration has completed.
        for (uint32_t i = 64; i < original.bonsai_plan.count; ++i)
            hparams.bonsai_copy_metadata(i, original, original.bonsai_plan.visits[i].physical);
        hparams.n_layer_all = original.bonsai_plan.count;
    }
}

void llama_model_qwen35::load_arch_tensors''', 'architecture metadata')
    q = replace_once(q, '    for (int i = 0; i < n_layer; ++i) {\n        load_block_trunk(i, trunk_flags);', '''    const int n_physical_trunk = hparams.bonsai_plan.count ? 64 : n_layer;
    for (int i = 0; i < n_physical_trunk; ++i) {
        load_block_trunk(i, trunk_flags);''', 'physical tensors')
    q = replace_once(q, '    const bool narrow_last = crop_before_nextn(inp_out_ids);', '''    const bool narrow_last = crop_before_nextn(inp_out_ids);
    if (hparams.bonsai_plan.count && (cparams.n_capture_layers || cparams.embeddings_nextn))
        throw std::runtime_error("Loop Lab: auxiliary hidden-state capture not supported");
    ggml_tensor * lab_block_input = nullptr;
    ggml_tensor * lab_first_output = nullptr;''', 'block graph state')
    q = replace_once(q, '        res->t_layer_inp[il] = inpL;', '''        const auto & lab = hparams.bonsai_plan.visits[il];
        const bool lab_active = hparams.bonsai_plan.count != 0;
        // This is a graph-construction marker, never evidence of execution.
        if (lab_active) bonsai_diag::graph_layer(il, lab.physical, lab.pass, lab.strength);
        if (lab_active && lab.first) {
            if (lab.euler) lab_block_input = inpL;
            if (lab.pass == 0) lab_first_output = nullptr;
        }
        res->t_layer_inp[il] = inpL;''', 'block input')
    q = replace_once(q, '        if (il == n_layer - 1 && crop_before_nextn(inp_out_ids)) {', '''        if (lab_active && !lab.euler && lab.pass > 0 && lab.strength != 1.0f)
            cur = ggml_scale(ctx0, cur, lab.strength);
        if (il == n_layer - 1 && crop_before_nextn(inp_out_ids)) {''', 'attention residual')
    q = replace_once(q, '        cur = build_layer_ffn(attn_post_norm, il);', '''        cur = build_layer_ffn(attn_post_norm, il);
        if (lab_active && !lab.euler && lab.pass > 0 && lab.strength != 1.0f)
            cur = ggml_scale(ctx0, cur, lab.strength);''', 'FFN residual')
    q = replace_once(q, '        // Input for next layer\n        inpL = cur;', '''        // Blend the whole block, not the two individual residual branches.
        if (lab_active && lab.last) {
            const bool cropped = il == n_layer - 1 && narrow_last;
            if (lab.euler && lab.strength != 1.0f) {
                auto * base = lab_block_input;
                if (cropped) base = ggml_get_rows(ctx0, base, inp_out_ids);
                cur = ggml_add(ctx0, base, ggml_scale(ctx0, ggml_sub(ctx0, cur, base), lab.strength));
            }
            // Optional hidden contrast; retain first pass only when requested.
            if (lab.contrast != 0.0f) {
                if (lab.pass == 0) lab_first_output = cur;
                if (lab.final_pass) {
                    auto * base = lab_first_output;
                    if (cropped) base = ggml_get_rows(ctx0, base, inp_out_ids);
                    cur = ggml_add(ctx0, cur, ggml_scale(ctx0, ggml_sub(ctx0, cur, base), lab.contrast));
                }
            }
        }
        // Input for next layer
        inpL = cur;''', 'block blend and contrast')
    m = replace_once(m, '    const int n_gpu_layers = this->n_gpu_layers();', '''    const int n_gpu_layers = this->n_gpu_layers();
    if (hparams.bonsai_plan.count && (n_devices() != 1 || n_gpu_layers < n_layer_all + 1))
        throw std::runtime_error("Loop Lab requires single device and full offload (-ngl 999)");''', 'device restrictions')
    m = replace_once(m, '        for (int i = 0; i < n_layer_all; ++i) {\n            auto & layer = layers[i];\n\n            // attention weight scales (per-tensor, shape {1})', '''        const int n_scale_layers = hparams.bonsai_plan.count ? 64 : n_layer_all;
        for (int i = 0; i < n_scale_layers; ++i) {
            auto & layer = layers[i];

            // attention weight scales (per-tensor, shape {1})''', 'physical scales')
    m = replace_once(m, '    ml.done_getting_tensors();', '''    ml.done_getting_tensors();
    if (hparams.bonsai_plan.count) {
        if (layers.size() != hparams.bonsai_plan.count || pimpl->dev_layer.size() != layers.size())
            throw std::runtime_error("Loop Lab unexpected layer allocation");
        const auto original = hparams;
        const auto physical = layers;
        const auto physical_devices = pimpl->dev_layer;
        uint32_t recurrent = 0;
        for (uint32_t dst = 0; dst < original.bonsai_plan.count; ++dst) {
            const auto & v = original.bonsai_plan.visits[dst];
            const auto src = v.physical;
            layers[dst] = physical[src];
            pimpl->dev_layer[dst] = physical_devices[src];
            hparams.bonsai_copy_metadata(dst, original, src);
            const auto & a = physical[src];
            const auto & b = layers[dst];
            const auto * out = hparams.is_recr(dst) ? b.ssm_out : b.wo;
            if (!b.ffn_down || !b.attn_norm || !out || b.ffn_down != a.ffn_down ||
                b.attn_norm != a.attn_norm || b.ffn_up != a.ffn_up || b.ffn_gate != a.ffn_gate ||
                b.attn_post_norm != a.attn_post_norm || b.wqkv != a.wqkv || b.wq != a.wq ||
                b.wk != a.wk || b.wv != a.wv || b.wo != a.wo || b.ssm_out != a.ssm_out) {
                bonsai_diag::failure("loop_engine", "TENSOR_ALIAS_INVALID", "model_load",
                    "shared_weights", "alias_validation", "CPU", "", "llama-model.cpp",
                    "Logical descriptor did not point to required physical tensors",
                    "non-null matching physical aliases", "missing or different pointer",
                    "", int(dst), int(src), v.pass);
                throw std::runtime_error("Loop Lab tensor alias validation failed");
            }
            recurrent += hparams.is_recr(dst) ? 1 : 0;
            LLAMA_LOG_INFO("Bonsai visit %u physical %u pass %u mode %s strength %.8g contrast %.8g\\n",
                dst, src, v.pass + 1, v.euler ? "Euler" : "residual", double(v.strength), double(v.contrast));
        }
        LLAMA_LOG_INFO("Bonsai Lab: 64 physical layers, %u logical, %u recurrent, %u attention\\n",
            hparams.bonsai_plan.count, recurrent, hparams.bonsai_plan.count - recurrent);
    }''', 'logical order')
    c = replace_once(c, '    // every sampler builds n_outputs_max_per_seq chains, see llm_graph_context::build_sampling', '''    if (model.hparams.bonsai_plan.count) {
        res = bonsai_lab::graph_budget(res, model.hparams.bonsai_plan.count);
    }
    // every sampler builds n_outputs_max_per_seq chains, see llm_graph_context::build_sampling''', 'graph reservation')
    c = replace_once(c, '    cparams.n_seq_max = std::max(1u, params.n_seq_max);', '''    if (hparams.bonsai_plan.count && (params.n_seq_max > 1 || params.n_rs_seq > 0 ||
            params.ctx_type != LLAMA_CONTEXT_TYPE_DEFAULT))
        throw std::runtime_error("Loop Lab supports one ordinary non-speculative sequence only");
    cparams.n_seq_max = std::max(1u, params.n_seq_max);''', 'context restrictions')
    return dict(zip(REL, (h,q,m,c)))

def checked_path(p, allow_missing=False):
    # Reject symlinks, Windows reparse points (including junctions), hardlinks.
    p = Path(os.path.abspath(p))
    for part in reversed((p, *p.parents)):
        try:
            info = part.lstat()
        except FileNotFoundError:
            if allow_missing: continue
            raise
        if stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & 0x400:
            raise ValueError(f'Reparse point or symlink refused: {part}')
        if stat.S_ISREG(info.st_mode) and info.st_nlink != 1:
            raise ValueError(f'Hard-linked file refused: {part}')
    return p

def verify_repo(repo):
    root = checked_path(ROOT)
    expected = root / '.build-work' / 'prism-src'
    repo = checked_path(repo)
    if repo != expected or repo.resolve() != expected:
        raise ValueError(f'Only the disposable checkout {expected} is allowed')
    if not checked_path(repo / '.git').is_dir():
        raise ValueError('Standalone Git checkout required')
    if git(repo, 'rev-parse', '--show-toplevel').decode().strip().replace('\\','/').lower() != repo.as_posix().lower():
        raise ValueError('Wrong Git root')
    if git(repo, 'rev-parse', 'HEAD').decode().strip() != PIN:
        raise ValueError('Wrong pinned revision')
    if git(repo, 'remote', 'get-url', 'origin').decode().strip() != ORIGIN:
        raise ValueError('Wrong origin')
    if git(repo, 'status', '--porcelain', '--untracked-files=all'):
        raise ValueError('Checkout is not clean')
    for rel in REL:
        p = checked_path(repo / rel)
        if not p.is_file(): raise ValueError(f'Not a regular source file: {rel}')
    return repo

def make_diff(original, modified):
    return ''.join(''.join(difflib.unified_diff(original[p].splitlines(True), modified[p].splitlines(True),
              fromfile='a/'+p, tofile='b/'+p)) for p in REL).encode('utf-8')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', required=True, type=Path)
    parser.add_argument('--apply', action='store_true', help='Only allowed on a GitHub-hosted CI runner')
    args = parser.parse_args()
    repo = verify_repo(args.repo)
    if args.apply:
        if os.environ.get('GITHUB_ACTIONS') != 'true' or os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
            raise ValueError('Apply refused outside a GitHub-hosted runner')
        if Path(os.environ.get('GITHUB_WORKSPACE','')).resolve() != ROOT:
            raise ValueError('Workspace mismatch')
    original = {p: (repo/p).read_bytes().decode('utf-8') for p in REL}
    if any('\r' in t or not t.endswith('\n') for t in original.values()):
        raise ValueError('Source must use LF and end with newline')
    patch = make_diff(original, transform(original))
    git(repo, 'apply', '--check', '--whitespace=error', '-', data=patch)
    if args.apply:
        git(repo, 'apply', '--whitespace=error', '-', data=patch)
        git(repo, 'diff', '--check')
        if set(git(repo,'diff','--name-only').decode().splitlines()) != set(REL):
            raise ValueError('Unexpected changed files')
        print('Applied to pinned disposable checkout; build still required.', file=sys.stderr)
    else:
        print('Dry run passed; no source files written.', file=sys.stderr)
    sys.stdout.buffer.write(patch)

if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as e:
        sys.exit(f'FAIL: {e}')
