'use strict'
// Standalone renderer QA. All records are synthetic, SQLite is disposable,
// and Chromium is headless with a fresh profile and no external requests.
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const assert = require('node:assert/strict')
const { chromium } = require('playwright-core')
const { build } = require('esbuild')
const { createLife } = require('../desktop/life.cjs')
const fixture = `
import React, {useState} from 'react'
import {createRoot} from 'react-dom/client'
import './base.css'
import {Shell} from './Shared'
import Life from './Life'
import Tour from './Tour'
import './DesktopParity.css'
import './MemoryParity.css'
const events={}
window.emit=(name,p)=>{for(const handler of events[name]||[])handler(p)}
window.jarvis={
  on:(name,fn)=>{const s=events[name]??=new Set();s.add(fn);return ()=>s.delete(fn)},
  call:(name,p)=>window.invoke(name,p)
}
function App(){
  const [language,set]=useState('zh')
  const [initial,go]=useState(null)
  const [active,setActive]=useState(true)
  const [tour,setTour]=useState(false)
  const [homeScope,setScope]=useState('all')
  window.setActive=setActive
  window.setTour=setTour
  window.setScope=setScope
  window.go=go
  window.lang=set
  return <Shell.Provider value={{t:(zh,en)=>language==='zh'?zh:en,boot:{settings:{lang:language,homeScope}}}}>
    <main data-view="memory" style={{position:'absolute',inset:0}}>
      <Life page="memory" active={active} lang={language} initial={initial}/>
      {tour && <Tour page="memory"/>}
    </main>
  </Shell.Provider>
}
createRoot(document.getElementById('root')).render(<App/>)
`
async function main() {
  const root = fs.mkdtempSync(path.join(process.env.JARVIS_TEST_ROOT || os.tmpdir(), 'memory-view-'))
  const screens = process.argv[2]
    ? path.resolve(process.argv[2])
    : fs.mkdtempSync(path.join(os.tmpdir(), 'memory-shots-'))
  fs.mkdirSync(screens, { recursive: true })
  const { outputFiles } = await build({
    stdin: { contents: fixture, loader: 'tsx', resolveDir: path.resolve(__dirname, '../src') },
    bundle: true,
    write: false,
    loader: { '.png': 'dataurl' },
    outdir: 'no-write',
    format: 'iife',
    minify: true,
    plugins: [
      {
        name: 'memory-only',
        setup(b) {
          b.onResolve({ filter: /^\.\/(Render|Chat)$/ }, (q) => ({ path: q.path, namespace: 'stub' }))
          b.onLoad({ filter: /.*/, namespace: 'stub' }, () => ({
            contents: 'export const Rich=()=>null,Question=()=>null',
          }))
        },
      },
    ],
  })
  const browser = await chromium.launch({
    ...(process.env.PARITY_CHROMIUM
      ? { executablePath: process.env.PARITY_CHROMIUM }
      : { channel: 'chrome' }),
    headless: true,
    args: ['--disable-background-networking', '--disable-extensions', '--disable-sync'],
  })
  const page = await browser.newPage({ viewport: { width: 930, height: 682 }, reducedMotion: 'reduce' })
  const errors = []
  page.on('pageerror', (e) => errors.push(e.message))
  page.setDefaultTimeout(4500)
  const turns = []
  let finish
  const life = createLife({
    root,
    sandbox: true,
    autoTick: false,
    agents: {
      run: async (request) => {
        turns.push(request)
        if (request.prompt === 'wait') await new Promise((resolve) => { finish = resolve })
        return { text: 'Reply ' + turns.length }
      },
      cancel: () => finish?.(),
    },
    emit: (key, data) =>
      page.evaluate(([key, data]) => window.emit?.(key, data), [key, data]).catch(() => {}),
  })
  const calls = []
  try {
    await page.exposeFunction('invoke', async (name, p = {}) => {
      calls.push(name)
      if (name === 'preferences') return { data: true }
      if (!name.startsWith('life.')) return { error: 'fixture only' }
      try {
        return { data: await life.handle(name.slice(5), p) }
      } catch (e) {
        return { error: e.message }
      }
    })
    await page.route('**/*', (route) => route.abort())
    await page.route('https://fixture.invalid/', (route) => route.fulfill({
      contentType: 'text/html',
      body: '<html><head><meta charset="UTF-8"></head><body style="margin:0"><div id="root"></div></body></html>',
    }))
    await page.goto('https://fixture.invalid/')
    await page.addStyleTag({ content: outputFiles.find((f) => f.path.endsWith('.css')).text })
    await page.addScriptTag({ content: outputFiles.find((f) => f.path.endsWith('.js')).text })
    const panel = page.getByTestId('life-memory')
    const b = (name) => panel.getByRole('button', { name, exact: true })
    const captures = []
    const shot = async (name) => {
      captures.push(name)
      await page.mouse.move(2, 2)
      await page.evaluate(() => document.fonts.ready)
      assert.ok(await panel.evaluate((el) => el.scrollWidth <= el.clientWidth + 1), 'clipped ' + name)
      await page.screenshot({ path: path.join(screens, name + '.png') })
    }
    const choose = async (name) =>
      panel.locator('.lf-kind > button:first-child').filter({ hasText: name }).click()
    await b('查看示例').waitFor()
    await panel.getByText('暂无记忆', { exact: true }).waitFor()
    assert.ok(
      await panel
        .locator('.lf-kind .mp-art')
        .first()
        .evaluate((el) => el.getBoundingClientRect().width >= 30),
    )
    const artwork = async (selector, width = 200) => {
      const counts = await page.locator(selector).evaluateAll(async (els) =>
        Promise.all(
          els.map(async (el) => {
            const image = new Image()
            image.src = getComputedStyle(el).backgroundImage.slice(5, -2)
            await image.decode()
            return image.naturalWidth
          }),
        ),
      )
      assert.ok(counts.length && counts.every((n) => n === width), selector + ' rendered locally')
    }
    const categories = [
      ['人物', 'people'],
      ['项目', 'projects'],
      ['任务', 'tasks'],
      ['知识', 'knowledge'],
      ['生活', 'life'],
    ]
    const modal = page.locator('dialog.lf-modal[open]').last()
    const detail = page.locator('dialog.mp-detail[open]')
    const close = () => page.keyboard.press('Escape')
    await artwork('.lf-kind [data-motif]')
    await artwork('[data-hero=all]', 885)
    await shot('empty-dark')
    for (const [name, key] of categories) {
      await choose(name)
      if (key === 'people') await b('隐藏示例').click()
      await artwork('[data-hero=' + key + ']', 885)
      await shot('empty-' + key)
      await panel.locator('.mp-welcome .lf-row button').last().click()
      assert.equal(await modal.getByLabel('类别', { exact: true }).inputValue(), key)
      if (key === 'life') assert.ok(await modal.getByLabel('私密', { exact: true }).isChecked())
      await close()
    }
    await choose('总览')
    await page.evaluate(() => document.documentElement.classList.add('light'))
    await artwork('[data-hero=all]', 885)
    await shot('empty-light')
    await page.evaluate(() => document.documentElement.classList.remove('light'))
    console.log('PASS artwork · five native motifs, light/dark welcome and typed drafts')
    await b('查看示例').click()
    await panel.locator('.lf-cell').nth(14).waitFor()
    assert.equal(await page.getByTestId('life-memory-ask').count(), 0)
    await shot('sample-dark')
    await panel.locator('.lf-cell').first().click()
    await modal.getByText('仅供预览，不会保存到记忆库。').waitFor()
    assert.equal(await modal.locator('input,textarea').count(), 0)
    await artwork('.mp-detail [data-portrait]')
    assert.equal(await detail.getByTestId('memory-detail-edit').count(), 0)
    await shot('sample-person')
    const linked = (title) => detail.locator('.mp-related').filter({ hasText: title })
    await linked('城市切片').click()
    await detail.getByRole('heading', { name: '城市切片' }).waitFor()
    await linked('确认展览动线').click()
    await detail.getByRole('heading', { name: '确认展览动线' }).waitFor()
    await detail.getByRole('button', { name: '返回上条记忆' }).click()
    await detail.getByRole('heading', { name: '城市切片' }).waitFor()
    await close()
    await b('网格').click()
    assert.equal(await panel.locator('.lf-grid .lf-cell').count(), 15)
    await shot('sample-grid')
    await choose('人物')
    await panel.locator('.lf-person').nth(4).waitFor()
    await artwork('.lf-person [data-portrait]')
    await shot('sample-people')
    await b('亲人 · 3').click()
    assert.equal(await panel.locator('.lf-person').count(), 3)
    await panel.locator('.lf-person').first().click()
    await panel.getByTestId('people-profile').getByText('亲人', { exact: true }).waitFor()
    await b('查看详情').click()
    await detail.getByText('亲人', { exact: true }).waitFor()
    await close()
    assert.equal(await panel.getByTestId('people-import-open').count(), 0)
    for (const [title, key, kind, n] of [
      ['项目', 'projects', '.lf-project', 2],
      ['任务', 'tasks', '.lf-task', 2],
      ['知识', 'knowledge', '.lf-knowledge', 2],
      ['生活', 'life', '.lf-journal-entry', 1],
    ]) {
      await choose(title)
      const board = panel.locator('[data-board="' + key + '"]')
      await board
        .locator(kind)
        .nth(n - 1)
        .waitFor()
      assert.equal(await board.locator(kind).count(), n)
      assert.equal(await board.locator('select.lf-topic-status').count(), 0)
      assert.equal(await board.getByRole('button', { name: /新增任务|添加任务|讨论/ }).count(), 0)
      if (key === 'tasks')
        assert.ok(await board.getByRole('button', { name: '标记完成' }).first().isDisabled())
      if (key === 'projects') assert.equal(await board.getByRole('progressbar').innerText(), '0/2')
      await shot('sample-' + key)
      await board
        .locator(kind + ' .lf-topic-body')
        .first()
        .click()
      await detail.getByText('示例', { exact: true }).waitFor()
      assert.equal(await modal.locator('input,select,textarea').count(), 0)
      await close()
    }
    await b('退出示例').click()
    await panel.locator('[data-hero=all]').waitFor()
    console.log('PASS sample · portraits, groups, relation history and five read-only boards')
    assert.equal((await life.handle('memory.list', { scope: 'all' })).items.length, 0)
    assert.ok(!calls.some((k) => k.endsWith('.save')))
    await page.evaluate(() => document.documentElement.classList.add('light'))
    const people = []
    for (const title of [
      '林一',
      '丁安',
      '齐欢',
      '江南',
      '左徽',
      '小桐',
      '宁禾',
      '苏羽',
      '方辰',
      '周遥',
      '乔木',
      '阿澄',
      '关澜',
      '陈初',
      '夏宁',
      '温澄',
      '知南',
      '纯白',
      '木子',
      '梅子',
      '何夕',
      '赵易',
      '唐星',
      '高唯',
    ])
      people.push(
        await life.handle('memory.save', {
          title,
          category: 'people',
          state: 4,
          body: '一起筹备春季展览，负责场地和观众动线。',
        }),
      )
    const projects = []
    for (const name of ['河畔小志', '城市切片'])
      projects.push(
        await life.handle('memory.save', {
          category: 'projects',
          title: name,
          links: people.slice(0, 3).map((p) => p.id),
          state: 1,
          body: '春季影像展，已选定入组作品。下一步确认展场动线。',
        }),
      )
    for (const [state, title] of ['整理清单', '确认展览动线', '校对双语导览', '交付'].entries())
      await life.handle('memory.save', {
        category: 'tasks',
        state: state + 1,
        title,
        body: '和林一逐一核对入口、出口和无障碍路线。',
        links: [projects[1].id],
        pinned: true,
      })
    for (const [i, title] of ['城市声音采集', '柔光下的印刷测试'].entries())
      await life.handle('memory.save', {
        category: 'knowledge',
        title,
        state: i ? 5 : 2,
        body: '比较了哑光与亮面纸在窗边的反光表现。',
        links: [projects[i].id],
        fields: { 'Evidence & counterexamples': '样张对比，两组照明测试。' },
      })
    await life.handle('memory.save', {
      category: 'life',
      state: 3,
      title: '晨跑记录',
      body: '沿着运河跑了三公里。',
    })
    await panel.locator('.lf-cell').nth(32).waitFor()
    await shot('overview-light')
    const publicProject = projects[1]
    const openProject = async () => panel.locator('.lf-cell').filter({ hasText: '城市切片' }).first().click()
    await openProject()
    await detail.getByRole('heading', { name: '城市切片' }).waitFor()
    await shot('detail-project')
    await linked('交付').click()
    await detail.getByRole('heading', { name: '交付' }).waitFor()
    await shot('detail-task')
    await detail.getByRole('button', { name: '返回上条记忆' }).click()
    await detail.getByRole('button', { name: '置顶', exact: true }).click()
    await detail.getByRole('button', { name: '取消置顶', exact: true }).waitFor()
    await detail.getByRole('button', { name: '删除', exact: true }).click()
    await modal.getByText('此操作无法撤销。').waitFor()
    await close()
    await detail.getByRole('heading', { name: '城市切片' }).waitFor()
    await detail.getByLabel('新建关联').selectOption('knowledge')
    await modal.getByText('城市切片', { exact: true }).waitFor()
    await close()
    await openProject()
    await detail.getByTestId('memory-detail-edit').click()
    assert.equal(await modal.locator('.mp-editor-title').inputValue(), '城市切片')
    await close()
    await panel.getByPlaceholder('搜索记忆').fill('河畔小志')
    await panel.locator('.lf-cell').nth(1).waitFor({ state: 'hidden' })
    await b('查看示例').click()
    await choose('生活')
    await b('退出示例').click()
    assert.equal(await panel.getByPlaceholder('搜索记忆').inputValue(), '河畔小志')
    await panel.getByPlaceholder('搜索记忆').fill('')
    const probe = await life.handle('memory.save', {
      title: '探针',
      category: 'knowledge',
      body: '**合成** $x^2$ ![isolated](file:///fiction/image.txt) [fixture](https://fixture.invalid)',
      fields: { 0: '字段兼容' },
    })
    await panel.locator('.lf-cell').filter({ hasText: '探针' }).click()
    await detail.getByText('字段兼容').waitFor()
    await detail.locator('.katex').waitFor()
    assert.equal(await detail.locator('a,img').count(), 0)
    await detail.locator('.lf-topic-status').selectOption('1')
    await page.waitForFunction(
      () => document.querySelector('.mp-detail select.lf-topic-status')?.value === '1',
    )
    const saved = (await life.handle('memory.list', { scope: 'all', id: probe.id })).items[0]
    assert.equal(saved.state, 1)
    await life.handle('memory.delete', { id: saved.id, version: saved.version })
    await detail.getByText('这条记忆已不在当前记忆库中').waitFor()
    assert.equal(await detail.locator('.mp-edit,footer').count(), 0)
    await close()
    assert.equal(calls.filter((k) => /^(?:files\.|chat\.send$|open$)/.test(k)).length, 0)
    console.log(
      'PASS detail · drill-down, pin, delete confirmation, linked draft, live deletion, private-safe markdown',
    )
    await page.evaluate((id) => window.go({ sidebarTopic: 'projects', detailID: id }), publicProject.id)
    await detail.getByRole('heading', { name: '城市切片' }).waitFor()
    await close()
    await choose('总览')
    await panel.locator('.lf-cell').nth(32).waitFor()
    const ask = panel.getByTestId('life-memory-ask')
    const chat = page.getByTestId('life-memory-chat')
    const prompt = chat.locator('textarea')
    const button = (name) => chat.getByRole('button', { name, exact: true })
    const options = () => button('对话选项').click()
    const focused = (locator) => locator.evaluate((el) => el === document.activeElement)
    assert.equal(await panel.locator('.lf-agent, textarea').count(), 0)
    await page.evaluate(() => window.setTour(true))
    const tour = page.locator('.j-tour:popover-open')
    await tour.getByText('询问记忆', { exact: true }).waitFor()
    assert.ok(await ask.evaluate((el) => el.classList.contains('j-target')))
    await tour.locator('[data-qa=next]').click()
    await tour.getByText('让记忆更准确', { exact: true }).waitFor()
    assert.ok(await ask.evaluate((el) => el.classList.contains('j-target')))
    await ask.press('Enter')
    await prompt.waitFor()
    await tour.waitFor({ state: 'hidden' })
    assert.ok(await focused(prompt))
    await shot('ask-light')
    await options()
    assert.ok(await chat.getByTestId('life-allow-manual-once').isDisabled())
    await close()
    await prompt.fill('暂存的对话草稿')
    await prompt.press('Shift+Enter')
    assert.equal(await prompt.inputValue(), '暂存的对话草稿\n')
    await prompt.dispatchEvent('keydown', { key: 'Enter', isComposing: true })
    await prompt.press('Control+Enter')
    await close()
    await chat.waitFor({ state: 'hidden' })
    assert.ok(await focused(ask))
    await tour.waitFor()
    await page.evaluate(() => window.setTour(false))
    await choose('人物')
    await panel.locator('.lf-person').nth(23).waitFor()
    assert.equal(await ask.count(), 0)
    await choose('总览')
    await ask.click()
    assert.equal(await prompt.inputValue(), '暂存的对话草稿\n')
    await options()
    await button('只读检索').click()
    assert.equal(await prompt.inputValue(), '')
    await prompt.fill('只读查询')
    await prompt.press('Enter')
    await chat.getByText('Reply 1').waitFor()
    assert.ok(!turns[0].dynamicTools.some((it) => it.name === 'memory_update'))
    await options()
    assert.equal(await chat.getByTestId('life-allow-manual-once').count(), 0)
    await button('搜索与整理').click()
    assert.equal(await prompt.inputValue(), '暂存的对话草稿\n')
    assert.equal(await chat.getByText('Reply 1').count(), 0)
    await prompt.fill('仅本次修改指定记录')
    const direct = chat.getByTestId('life-allow-manual-once')
    await options()
    await direct.click()
    await modal.getByText('仅本次修改指定记录').waitFor()
    await close()
    await page.getByRole('dialog', { name: '本次允许直接编辑手动记忆？' }).waitFor({ state: 'hidden' })
    assert.ok(await focused(prompt))
    assert.equal(turns.length, 1)
    await options()
    await direct.click()
    await modal.getByRole('button', { name: '仅本次允许并发送' }).click()
    await chat.getByText('Reply 2').waitFor()
    assert.doesNotMatch(turns[1].system, /protected by default/)
    assert.equal(turns[1].history.length, 0)
    await prompt.fill('wait')
    await prompt.press('Enter')
    await button('停止').waitFor()
    await button('完成').click()
    await ask.click()
    await button('停止').waitFor()
    assert.match(turns[2].system, /protected by default/)
    await button('停止').click()
    await chat.getByText('已停止。').waitFor()
    await prompt.fill('受保护草稿')
    await options()
    await direct.click()
    await page.evaluate(() => window.setScope('none'))
    await chat.getByText(/记忆检索已关闭。/).waitFor()
    assert.equal(await page.locator('dialog[open]').count(), 1)
    assert.equal(await chat.locator('textarea,.lf-msg').count(), 0)
    assert.equal(turns.length, 3)
    await page.evaluate(() => window.setScope('all'))
    await chat.getByText('Reply 2').waitFor()
    assert.equal(await prompt.inputValue(), '受保护草稿')
    await button('新对话').click()
    assert.equal(await prompt.inputValue(), '')
    await prompt.fill('新对话草稿')
    await button('历史记录').click()
    await modal.getByRole('button', { name: '仅本次修改指定记录' }).click()
    assert.equal(await prompt.inputValue(), '受保护草稿')
    await button('新对话').click()
    assert.equal(await prompt.inputValue(), '新对话草稿')
    await button('清空输入').click()
    assert.ok(await focused(prompt))
    await prompt.fill('wait')
    await prompt.press('Enter')
    await button('停止').waitFor()
    await button('完成').click()
    finish()
    await page.waitForFunction(() => !document.querySelector('[data-testid=life-memory-ask] .lucide-message-circle'))
    assert.equal(await chat.count(), 0)
    await ask.click()
    await chat.getByText('Reply 4').waitFor()
    await prompt.fill('wait')
    await prompt.press('Enter')
    await button('停止').waitFor()
    await page.evaluate(() => window.setScope('work'))
    await chat.getByText(/工作记忆（非私密）/).waitFor()
    assert.equal(await chat.locator('.lf-msg').count(), 0)
    await page.evaluate(() => window.setScope('all'))
    await chat.getByText('已停止。').waitFor()
    await button('历史记录').click()
    await modal.getByRole('button', { name: '仅本次修改指定记录' }).click()
    assert.equal(await prompt.inputValue(), '受保护草稿')
    await page.evaluate(() => window.setActive(false))
    await chat.waitFor({ state: 'hidden' })
    await page.evaluate(() => window.setActive(true))
    await ask.click()
    assert.equal(await prompt.inputValue(), '受保护草稿')
    await button('完成').click()
    await choose('人物')
    await panel.locator('.lf-person').nth(23).waitFor()
    console.log('PASS Ask Memory · tour, IME, focus, scope isolation, drafts, one-time approval, background and stop')
    await page.waitForFunction(() => document.querySelector('.lf-flow')?.dataset.motion === 'reduced')
    await page.evaluate(
      () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
    )
    await shot('people-light')
    await page.setViewportSize({ width: 660, height: 595 })
    await page.waitForFunction(() => {
      const g = document.querySelector('.lf-graph')
      return g.scrollWidth <= g.clientWidth + 1 && g.scrollHeight <= g.clientHeight + 1
    })
    await shot('people-compact')
    await page.setViewportSize({ width: 930, height: 682 })
    for (const [title, key] of [
      ['项目', 'projects'],
      ['任务', 'tasks'],
      ['知识', 'knowledge'],
      ['生活', 'life'],
    ]) {
      await choose(title)
      await panel.locator('[data-board="' + key + '"]').waitFor()
      await shot(key + '-light')
    }
    await b('新建生活').click()
    await modal.locator('.mp-editor-title').waitFor()
    await shot('edit-life')
    await page.keyboard.press('Escape')
    await choose('总览')
    await page.evaluate(() => window.lang('en'))
    await page.setViewportSize({ width: 640, height: 570 })
    await panel.getByPlaceholder('Search memories').waitFor()
    for (const width of [560, 624, 626, 700, 720, 762, 812, 840, 930, 640]) {
      await page.setViewportSize({ width, height: 570 })
      const clipped = await panel.locator('.lf-kind > button:first-child > span').evaluateAll((labels) =>
        labels.filter((el) => el.scrollWidth > el.clientWidth + 1).map((el) => el.textContent),
      )
      assert.deepEqual(clipped, [], 'English memory labels at ' + width)
    }
    await shot('overview-en-compact')
    await page.evaluate(() => document.documentElement.classList.remove('light'))
    await b('Ask Memory').click()
    await button('Chat options').click()
    assert.ok(await chat.evaluate((el) => el.scrollWidth <= el.clientWidth + 1))
    assert.ok(await direct.evaluate((el) => {
      const r = el.getBoundingClientRect()
      return r.left > 0 && r.right <= innerWidth && r.bottom <= innerHeight
    }))
    await shot('ask-en-dark-compact')
    await close()
    await button('Done').click()
    await page.evaluate(() => document.documentElement.classList.add('light'))
    await openProject()
    await detail.getByRole('button', { name: 'Edit' }).waitFor()
    assert.ok(
      await detail.evaluate(
        (el) => el.scrollWidth <= el.clientWidth + 1 && el.getBoundingClientRect().bottom <= innerHeight,
      ),
    )
    await shot('detail-en-compact')
    await close()
    console.log('PASS detail · sidebar deep link and English narrow window')
    assert.deepEqual(errors, [])
    console.log('Memory renderer passed,', captures.length, 'captures', screens)
  } finally {
    life.dispose()
    await browser.close()
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 })
  }
}
main().catch((e) => {
  console.error(e)
  process.exitCode = 1
})
