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
REL = ('src/llama-hparams.h', 'src/models/qwen35.cpp', 'src/llama-model.cpp')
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
    h, q, m = (original[p] for p in REL)
    if any('bonsai_loop4' in s for s in original.values()):
        raise ValueError('Already patched')
    h = replace_once(h, '    uint32_t n_layer_all;', '''    uint32_t n_layer_all;
    // Fixed experimental Loop4; disabled by default.
    bool bonsai_loop4 = false;
    float bonsai_loop4_strength = 0.125f;
    void bonsai_loop4_copy_metadata(int dst, int src) {
'''+''.join(f'        {f}[dst] = {f}[src];\n' for f in FIELDS)+'''    }''', 'hparams')
    q = replace_once(q, '#include "models.h"', '#include "models.h"\n#include <cstdlib>\n#include <cstring>\n#include <stdexcept>', 'headers')
    q = replace_once(q, '\n}\n\nvoid llama_model_qwen35::load_arch_tensors', '''
    if (const char * value = std::getenv("BONSAI_LOOP4")) {
        if (std::strcmp(value, "0.125") != 0 && std::strcmp(value, "0") != 0) {
            throw std::runtime_error("BONSAI_LOOP4 must be 0.125 or 0; unset to disable");
        }
        if (hparams.n_layer_all != 64 || hparams.n_layer_nextn != 0 ||
            hparams.n_layer_decision != 0 || hparams.n_expert != 0 ||
            ml.ftype != LLAMA_FTYPE_MOSTLY_PTQ1_0 ||
            hparams.n_layer_kv_from_start >= 0 || LLAMA_MAX_LAYERS < 68) {
            throw std::runtime_error("Loop4 requires dense 64-layer PTQ1_0 without MTP or restricted KV layers");
        }
        for (int i = 0; i < 64; ++i) {
            if (hparams.is_recr(i) != (i % 4 != 3) || hparams.is_swa(i)) {
                throw std::runtime_error("Loop4 requires the expected 3:1 DeltaNet/full-attention pattern");
            }
        }
        hparams.bonsai_loop4 = true;
        hparams.bonsai_loop4_strength = std::strcmp(value, "0") == 0 ? 0.0f : 0.125f;
        // Temporary metadata for allocation; original indices must remain intact
        // until all physical weights and optional scale tensors are registered.
        for (int i = 0; i < 4; ++i) {
            hparams.bonsai_loop4_copy_metadata(64 + i, 28 + i);
        }
        hparams.n_layer_all = 68;
    }
}

void llama_model_qwen35::load_arch_tensors''', 'architecture metadata')
    q = replace_once(q, '    for (int i = 0; i < n_layer; ++i) {\n        load_block_trunk(i, trunk_flags);', '''    const int n_physical_trunk = hparams.bonsai_loop4 ? 64 : n_layer;
    for (int i = 0; i < n_physical_trunk; ++i) {
        load_block_trunk(i, trunk_flags);''', 'physical tensors')
    q = replace_once(q, '        if (il == n_layer - 1 && crop_before_nextn(inp_out_ids)) {', '''        if (hparams.bonsai_loop4 && il >= 32 && il < 36) {
            cur = ggml_scale(ctx0, cur, hparams.bonsai_loop4_strength);
        }
        if (il == n_layer - 1 && crop_before_nextn(inp_out_ids)) {''', 'attention residual')
    q = replace_once(q, '        cur = build_layer_ffn(attn_post_norm, il);', '''        cur = build_layer_ffn(attn_post_norm, il);
        if (hparams.bonsai_loop4 && il >= 32 && il < 36) {
            cur = ggml_scale(ctx0, cur, hparams.bonsai_loop4_strength);
        }''', 'FFN residual')
    m = replace_once(m, '    const int n_gpu_layers = this->n_gpu_layers();', '''    const int n_gpu_layers = this->n_gpu_layers();
    if (hparams.bonsai_loop4 && (n_devices() != 1 || n_gpu_layers < 69)) {
        throw std::runtime_error("Loop4 requires a single device and full layer offload (-ngl 999)");
    }''', 'device restrictions')
    m = replace_once(m, '        for (int i = 0; i < n_layer_all; ++i) {\n            auto & layer = layers[i];\n\n            // attention weight scales (per-tensor, shape {1})', '''        const int n_scale_layers = hparams.bonsai_loop4 ? 64 : n_layer_all;
        for (int i = 0; i < n_scale_layers; ++i) {
            auto & layer = layers[i];

            // attention weight scales (per-tensor, shape {1})''', 'physical scales')
    m = replace_once(m, '    ml.done_getting_tensors();', '''    ml.done_getting_tensors();
    // Reorder only non-owning tensor descriptors, not tensor allocations.
    // Logical indices now match a physically expanded Loop4 GGUF, including
    // independent memory for each of the 68 visits and ordinary final-row handling.
    if (hparams.bonsai_loop4) {
        if (layers.size() != 68 || pimpl->dev_layer.size() != 68) {
            throw std::runtime_error("Loop4 unexpected logical layer allocation");
        }
        const auto copy_slot = [&](int dst, int src) {
            layers[dst] = layers[src];
            pimpl->dev_layer[dst] = pimpl->dev_layer[src];
            hparams.bonsai_loop4_copy_metadata(dst, src);
        };
        for (int i = 63; i >= 32; --i) {
            copy_slot(i + 4, i);
        }
        for (int i = 0; i < 4; ++i) {
            const int src = 28 + i, dst = 32 + i;
            copy_slot(dst, src);
            const auto & a = layers[src];
            const auto & b = layers[dst];
            const auto * out_a = hparams.is_recr(src) ? a.ssm_out : a.wo;
            const auto * out_b = hparams.is_recr(dst) ? b.ssm_out : b.wo;
            if (!a.ffn_down || !a.attn_norm || !out_a ||
                b.ffn_down != a.ffn_down || b.attn_norm != a.attn_norm || out_a != out_b) {
                throw std::runtime_error("Loop4 tensor alias validation failed");
            }
        }
        LLAMA_LOG_INFO("%s: Bonsai Loop4: 64 physical layers, 68 logical layers, strength %.3f\\n",
                       __func__, (double) hparams.bonsai_loop4_strength);
    }''', 'logical order')
    return dict(zip(REL, (h,q,m)))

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
