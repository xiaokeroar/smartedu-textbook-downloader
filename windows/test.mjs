import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import {
  VERSION,
  buildDownloadCandidates,
  extractContentId,
  formatBytes,
  getDefaultOutDir,
  main,
  parseArgs,
  pickSourceItem,
  sanitizeFilename,
  summarizeMetadata,
  toPublicMirrorUrl,
} from './textbook-downloader.mjs';

const ID = '81264e9e-22bc-4289-8389-13b40433b5ba';

test('VERSION 是语义化版本号', () => {
  assert.match(VERSION, /^\d+\.\d+\.\d+$/);
});

test('getDefaultOutDir 默认指向当前用户的 Downloads 文件夹', () => {
  const home = path.join(os.tmpdir(), 'smartedu-home-sample');
  assert.equal(getDefaultOutDir(home), path.join(home, 'Downloads'));
  assert.equal(getDefaultOutDir(), path.join(os.homedir(), 'Downloads'));
});

test('extractContentId 支持完整链接、contentId 参数、裸 UUID 和零宽字符', () => {
  assert.equal(
    extractContentId(
      `https://basic.smartedu.cn/tchMaterial/detail?contentType=assets_document&contentId=${ID}&catalogType=tchMaterial`,
    ),
    ID,
  );
  assert.equal(extractContentId(`https://example.com/detail?contentId=${ID.toUpperCase()}`), ID);
  assert.equal(extractContentId(`  ${ID}\u200B  `), ID);
  assert.equal(extractContentId(`contentId=${ID}`), ID);
  assert.throws(() => extractContentId('不是链接'), /无法从输入中识别 contentId/);
  assert.throws(() => extractContentId('   '), /输入为空/);
});

function sampleMeta() {
  return {
    id: ID,
    global_title: { 'zh-CN': '测试 教材' },
    provider_list: [{ name: '测试出版社' }],
    tag_list: [{ tag_name: '电子教材' }, { tag_name: '数学' }, { tag_name: '数学' }],
    size: 100,
    ti_items: [
      {
        ti_file_flag: 'image',
        ti_format: 'folder',
        ti_size: 100_000_000,
        ti_storages: ['https://r1-ndr-private.ykt.cbern.com.cn/edu_product/image'],
      },
      {
        ti_file_flag: 'source',
        ti_format: 'pdf',
        ti_is_source_file: true,
        ti_size: 99,
        ti_storages: [
          'https://r1-ndr-private.ykt.cbern.com.cn/edu_product/book.pdf',
          'https://r2-ndr-private.ykt.cbern.com.cn/edu_product/book.pdf',
          'https://r3-ndr-private.ykt.cbern.com.cn/edu_product/book.pdf',
          'https://r1-ndr-private.ykt.cbern.com.cn/edu_product/book.pdf',
        ],
        custom_properties: { requirements: [{ name: 'pagesize', value: '182' }] },
      },
    ],
  };
}

test('pickSourceItem 选择 source PDF，而不是图片文件夹', () => {
  const item = pickSourceItem(sampleMeta());
  assert.equal(item.ti_file_flag, 'source');
  assert.equal(item.ti_format, 'pdf');
  assert.equal(pickSourceItem({ ti_items: [] }), null);
});

test('summarizeMetadata 提取书名、出版社、页数、大小和标签', () => {
  const summary = summarizeMetadata(sampleMeta());
  assert.equal(summary.title, '测试 教材');
  assert.equal(summary.provider, '测试出版社');
  assert.equal(summary.pages, 182);
  assert.equal(summary.size, 99);
  assert.deepEqual(summary.tags, ['电子教材', '数学']);
  assert.equal(summary.id, ID);
});

test('toPublicMirrorUrl 去掉 -private 主机前缀', () => {
  assert.equal(
    toPublicMirrorUrl('https://r1-ndr-private.ykt.cbern.com.cn/edu_product/a.pdf'),
    'https://r1-ndr.ykt.cbern.com.cn/edu_product/a.pdf',
  );
  assert.equal(
    toPublicMirrorUrl('https://r2-ndr.ykt.cbern.com.cn/edu_product/a.pdf'),
    'https://r2-ndr.ykt.cbern.com.cn/edu_product/a.pdf',
  );
});

test('buildDownloadCandidates 生成去重后的公开镜像地址，并支持 --mirror 优先', () => {
  const { urls } = buildDownloadCandidates(sampleMeta());
  assert.deepEqual(
    urls.map((url) => new URL(url).hostname),
    ['r1-ndr.ykt.cbern.com.cn', 'r2-ndr.ykt.cbern.com.cn', 'r3-ndr.ykt.cbern.com.cn'],
  );
  assert.equal(new Set(urls).size, 3);
  assert.ok(urls.every((url) => !url.includes('-private')));

  const preferred = buildDownloadCandidates(sampleMeta(), 3).urls;
  assert.deepEqual(
    preferred.map((url) => new URL(url).hostname[1]),
    ['3', '1', '2'],
  );

  assert.throws(() => buildDownloadCandidates({ ti_items: [] }), /没有提供可下载的 PDF 原文/);
});

test('sanitizeFilename 处理非法字符、保留名、超长文件名', () => {
  assert.equal(sanitizeFilename('a/b\\c:d*e?f"g<h>i|j'), 'a_b_c_d_e_f_g_h_i_j');
  assert.equal(sanitizeFilename('  ...  '), '未命名教材');
  assert.equal(sanitizeFilename('CON'), '_CON');
  assert.equal(sanitizeFilename('nul.txt'), '_nul.txt');
  assert.ok(Array.from(sanitizeFilename('长'.repeat(200))).length <= 100);
  assert.equal(sanitizeFilename('普通书名', '备用'), '普通书名');
});

test('formatBytes 输出可读大小', () => {
  assert.equal(formatBytes(0), '0 B');
  assert.equal(formatBytes(1024), '1.00 KB');
  assert.equal(formatBytes(16_124_406), '15.38 MB');
});

test('parseArgs 解析输入、目录、优先节点和布尔选项', () => {
  const parsed = parseArgs([
    '-f',
    '--mirror',
    '2',
    '-d',
    'out',
    `https://basic.smartedu.cn/tchMaterial/detail?contentId=${ID}`,
  ]);
  assert.equal(parsed.force, true);
  assert.equal(parsed.mirror, 2);
  assert.equal(parsed.dir, 'out');
  assert.equal(parsed.inputs.length, 1);

  const equal = parseArgs(['--mirror=3', '--dir=exports', '--output=book.pdf', ID]);
  assert.equal(equal.mirror, 3);
  assert.equal(equal.dir, 'exports');
  assert.equal(equal.output, 'book.pdf');

  assert.throws(() => parseArgs(['--mirror', '9']), /只能是 1、2 或 3/);
  assert.throws(() => parseArgs(['--unknown']), /未知选项/);
});

test('main 能下载、自动切换镜像，并在第二次运行时跳过', async () => {
  const tmpDir = mkdtempSync(path.join(os.tmpdir(), 'smartedu-downloader-'));
  try {
    const pdf = Buffer.from('%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF\n', 'latin1');
    const meta = sampleMeta();
    meta.ti_items[1].ti_size = pdf.length;
    const calls = [];

    const fakeFetch = async (url) => {
      calls.push(String(url));
      if (String(url).includes('/details/')) {
        return new Response(JSON.stringify(meta), {
          status: 200,
          headers: { 'content-type': 'application/json' },
        });
      }
      if (String(url).startsWith('https://r1-ndr.ykt.cbern.com.cn/')) {
        return new Response('server error', { status: 500 });
      }
      if (String(url).startsWith('https://r2-ndr.ykt.cbern.com.cn/')) {
        return new Response(pdf, {
          status: 200,
          headers: { 'content-type': 'application/pdf', 'content-length': String(pdf.length) },
        });
      }
      return new Response('not found', { status: 404 });
    };

    let out = '';
    let err = '';
    const stdout = {
      isTTY: false,
      write(chunk) {
        out += chunk;
        return true;
      },
    };
    const stderr = {
      write(chunk) {
        err += chunk;
        return true;
      },
    };

    const code = await main([`https://basic.smartedu.cn/tchMaterial/detail?contentId=${ID}`], {
      fetchImpl: fakeFetch,
      stdout,
      stderr,
      cwd: tmpDir,
      homeDir: tmpDir,
    });
    assert.equal(code, 0, err);
    assert.equal(err, '');
    assert.match(out, /节点不可用：HTTP 500，自动切换下一个节点/);
    assert.match(out, /下载完成/);
    const target = path.join(tmpDir, 'Downloads', '测试 教材.pdf');
    assert.ok(existsSync(target));
    assert.ok(!existsSync(path.join(tmpDir, '教材下载')), '默认不应再保存到旧的「教材下载」文件夹');
    assert.deepEqual(readFileSync(target), pdf);
    assert.ok(calls.includes('https://r2-ndr.ykt.cbern.com.cn/edu_product/book.pdf'));
    assert.ok(!calls.some((url) => url.includes('-private')));

    out = '';
    const callCount = calls.length;
    const secondCode = await main([ID], {
      fetchImpl: fakeFetch,
      stdout,
      stderr,
      cwd: tmpDir,
      homeDir: tmpDir,
    });
    assert.equal(secondCode, 0, err);
    assert.match(out, /已存在且大小一致，跳过/);
    assert.equal(calls.length, callCount + 1, '第二次只需请求元数据，不应重新下载');

    // --dir 与 --output 同用时，--output 是相对保存目录的文件名。
    const thirdCode = await main([ID, '--dir', tmpDir, '--output', '自定义名称'], {
      fetchImpl: fakeFetch,
      stdout,
      stderr,
      cwd: os.tmpdir(),
    });
    assert.equal(thirdCode, 0, err);
    const customTarget = path.join(tmpDir, '自定义名称.pdf');
    assert.ok(existsSync(customTarget));
    assert.deepEqual(readFileSync(customTarget), pdf);

    // 只给 --output 时，相对文件名也放进默认下载目录。
    const fourthCode = await main([ID, '--output', '仅指定文件名'], {
      fetchImpl: fakeFetch,
      stdout,
      stderr,
      cwd: os.tmpdir(),
      homeDir: tmpDir,
    });
    assert.equal(fourthCode, 0, err);
    const outputOnlyTarget = path.join(tmpDir, 'Downloads', '仅指定文件名.pdf');
    assert.ok(existsSync(outputOnlyTarget));
    assert.deepEqual(readFileSync(outputOnlyTarget), pdf);
  } finally {
    rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('main 对无效输入返回非零退出码', async () => {
  let err = '';
  const code = await main(['不是链接'], {
    stdout: { isTTY: false, write: () => true },
    stderr: { write: (chunk) => ((err += chunk), true) },
    cwd: os.tmpdir(),
    fetchImpl: async () => {
      throw new Error('不应该请求网络');
    },
  });
  assert.equal(code, 1);
  assert.match(err, /无法从输入中识别 contentId/);
});
