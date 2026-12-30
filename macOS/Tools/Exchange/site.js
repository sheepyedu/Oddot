(() => {
  'use strict';

  // Exact alignment with macOS/Oddot/ExtraSources.swift TrustTier & CatalogCategory
  const OFFICIAL_IDS = new Set([
    'google-workspace', 'ms-teams', 'linear', 'slack', 'amap-maps', 'caiyun-weather',
    'mcdonalds', 'variflight', 'rollinggo-hotel', 'rail-12306', 'didi-ride', 'luckin-coffee',
    'kuaidi100', 'eastmoney', 'futu-cloud', 'qichacha', 'tianyancha', 'aqara-home',
    'hellobike-hitch', 'ctrip-wendao', 'qweather', 'zhihu-open', 'yuque', 'cubox',
    'neodb', 'dingtalk', 'wps365', 'flomo', 'tencent-meeting-mcp', 'feishu-workspace',
    'zhihu-mcp', 'baidu-maps', 'tencent-maps', 'fliggy', 'flight-master', 'weibo',
    'qq-music', 'douyin', 'ximalaya', 'baidu-netdisk', 'netease-music', 'smzdm',
    'huawei-health', 'tongcheng',
  ]);

  const LOCAL_OFFLINE_IDS = new Set([
    'cn-bills', 'cn-invoices', 'bilibili-shelf', 'xiaoyuzhou-podcast', 'social-snapshots',
    'rss-feeds', 'state-grid', 'ctrip-trips', 'taobao', 'jd-orders', 'pinduoduo', 'xianyu',
    'vipshop', 'meituan', 'eleme', 'dianping', 'dewu', 'freshippo', 'suning', 'sf-express',
    'cainiao', 'qunar', 'umetrip', 'dida-chuxing', 'air-china', 'china-southern', 'kuaishou',
    'keep-fitness',
  ]);

  const CATEGORY_MAP = {
    // 办公笔记
    'google-workspace': 'office', 'ms-teams': 'office', 'linear': 'office', 'slack': 'office',
    'yuque': 'office', 'cubox': 'office', 'dingtalk': 'office', 'wps365': 'office',
    'flomo': 'office', 'tencent-meeting-mcp': 'office', 'feishu-workspace': 'office',
    'baidu-netdisk': 'office', 'webdav-drives': 'office',
    // 地图出行
    'amap-maps': 'mapsTravel', 'caiyun-weather': 'mapsTravel', 'variflight': 'mapsTravel',
    'rollinggo-hotel': 'mapsTravel', 'rail-12306': 'mapsTravel', 'didi-ride': 'mapsTravel',
    'hellobike-hitch': 'mapsTravel', 'ctrip-wendao': 'mapsTravel', 'qweather': 'mapsTravel',
    'baidu-maps': 'mapsTravel', 'tencent-maps': 'mapsTravel', 'fliggy': 'mapsTravel',
    'flight-master': 'mapsTravel', 'rail-12306-trips': 'mapsTravel', 'ctrip-trips': 'mapsTravel',
    'qunar': 'mapsTravel', 'tongcheng': 'mapsTravel', 'umetrip': 'mapsTravel',
    'dida-chuxing': 'mapsTravel', 'air-china': 'mapsTravel', 'china-southern': 'mapsTravel',
    // 电商生活
    'mcdonalds': 'commerceLife', 'luckin-coffee': 'commerceLife', 'kuaidi100': 'commerceLife',
    'smzdm': 'commerceLife', 'taobao': 'commerceLife', 'jd-orders': 'commerceLife',
    'pinduoduo': 'commerceLife', 'xianyu': 'commerceLife', 'vipshop': 'commerceLife',
    'meituan': 'commerceLife', 'eleme': 'commerceLife', 'dianping': 'commerceLife',
    'dewu': 'commerceLife', 'freshippo': 'commerceLife', 'suning': 'commerceLife',
    'sf-express': 'commerceLife', 'cainiao': 'commerceLife',
    // 金融账单
    'cn-bills': 'financeBills', 'eastmoney': 'financeBills', 'futu-cloud': 'financeBills',
    'qichacha': 'financeBills', 'tianyancha': 'financeBills', 'ezbookkeeping': 'financeBills',
    'cn-invoices': 'financeBills', 'finance-local': 'financeBills', 'state-grid': 'financeBills',
    // 智能健康
    'aqara-home': 'smartHealth', 'home-assistant': 'smartHealth', 'health-phr': 'smartHealth',
    'huawei-health': 'smartHealth', 'keep-fitness': 'smartHealth',
  };

  const TIER_META = {
    official: { label: '官方通道', badgeClass: 'badge-official', pillLabel: '官方通道' },
    localOffline: { label: '纯本地离线', badgeClass: 'badge-local', pillLabel: '纯本地离线' },
    community: { label: '社区第三方', badgeClass: 'badge-community', pillLabel: '社区扩展' },
  };

  const CATEGORY_META = {
    office: { label: '办公笔记', keywords: '办公 协作 office work' },
    mapsTravel: { label: '地图出行', keywords: '出行 交通 maps travel' },
    commerceLife: { label: '电商生活', keywords: '电商 生活 购物 shopping life' },
    socialMedia: { label: '影音社交', keywords: '影音 社交 内容 social media' },
    financeBills: { label: '金融账单', keywords: '金融 财务 finance' },
    smartHealth: { label: '智能健康', keywords: '智能家居 健康 smart health' },
  };

  const EXTRA_KEYWORDS = {
    'taobao': '淘宝 天猫 reflow 购物 电商 订单',
    'jd-orders': '京东 jd 订单 保修 购物',
    'pinduoduo': '拼多多 pdd 拼单 订单 购物',
    'xianyu': '闲鱼 二手 挂单 交易',
    'vipshop': '唯品会 订单 购物',
    'meituan': '美团 外卖 团购 小票 美食 餐饮',
    'eleme': '饿了么 外卖 淘宝闪购 餐饮',
    'dianping': '大众点评 探店 美食 餐厅 门店 收藏',
    'dewu': '得物 潮品 球鞋 鉴别 订单',
    'freshippo': '盒马 生鲜 小票 买菜',
    'suning': '苏宁 家电 保修 订单',
    'mcdonalds': '麦当劳 汉堡 点餐 外卖 餐饮',
    'luckin-coffee': '瑞幸 咖啡 点单 自提',
    'smzdm': '什么值得买 海纳 比价 好价 优惠',
    'cn-bills': '微信账单 支付宝账单 订阅 记账 账单',
    'cn-invoices': '电子发票 数电 ofd 报销 发票',
    'ezbookkeeping': '记账 账本 账单 ledger',
    'state-grid': '国网 电费 电网 账单',
    'rail-12306': '高铁 火车票 余票 铁路 12306',
    'rail-12306-trips': '高铁 火车票 铁路行程 12306 邮件',
    'xiaohongshu-community': '小红书 xhs 种草 收藏 笔记',
    'bilibili-shelf': 'b站 bilibili 收藏夹 视频',
    'bilibili-community': 'b站 bilibili 观看清单 分p 视频',
    'flomo': 'flomo 浮墨 笔记 卡片笔记 memo',
    'yuque': '语雀 文档 知识库 笔记',
    'cubox': 'cubox 稍后读 书签 高亮 收藏 笔记',
    'feishu-workspace': '飞书 lark 日历 文档 任务 笔记',
    'dingtalk': '钉钉 待办 日程 文档 办公',
    'wps365': 'wps 文档 日程 办公',
    'tencent-meeting-mcp': '腾讯会议 会议 纪要 办公',
    'google-workspace': 'google gmail drive calendar 谷歌 邮箱 云盘 日历',
    'ms-teams': 'teams 微软 频道 聊天',
    'baidu-netdisk': '百度网盘 网盘 云盘 文件',
    'webdav-drives': '网盘 webdav openlist 夸克 云盘',
    'wechat-export': '微信 聊天记录 导出',
    'health-phr': 'apple health 苹果健康 体检 运动 健康',
    'huawei-health': '华为运动健康 步数 睡眠 健康',
    'keep-fitness': 'keep 跑步 健身 运动 gpx 健康',
    'aqara-home': '绿米 aqara 智能家居 设备',
    'home-assistant': 'home assistant ha 米家 涂鸦 美的 全屋智能',
    'amap-maps': '高德 地图 导航 路线',
    'baidu-maps': '百度 地图 导航 路线',
    'tencent-maps': '腾讯 地图 位置服务 导航',
    'qweather': '和风 天气 气象 预报',
    'caiyun-weather': '彩云 天气 气象 空气质量',
    'sf-express': '顺丰 快递 运单 物流',
    'cainiao': '菜鸟 驿站 取件码 快递 物流',
    'kuaidi100': '快递100 物流 查快递',
    'weibo': '微博 热搜 时间线',
    'douyin': '抖音 短视频 字幕',
    'kuaishou': '快手 短视频 分享',
    'douban-community': '豆瓣 书影音 电影 读书',
    'neodb': 'neodb 书影音 电影 读书 播客',
    'qq-music': 'qq音乐 音乐 歌单 听歌',
    'qq-music-community': 'qq音乐 音乐 歌单',
    'netease-music': '网易云音乐 音乐 歌单',
    'ximalaya': '喜马拉雅 播客 有声书',
    'xiaoyuzhou-podcast': '小宇宙 播客 笔记 单集',
    'zhihu-open': '知乎 问答 热榜',
    'zhihu-mcp': '知乎 收藏夹 问答 mcp',
    'toutiao': '今日头条 头条 新闻 热榜 收藏',
    'social-snapshots': '豆瓣 小红书 京东 evernote 有道 笔记 快照',
    'variflight': '飞常准 航班 机票 飞行',
    'flight-master': '航班管家 航班 机票 延误',
    'umetrip': '航旅纵横 航班 机票 日历 ics',
    'air-china': '国航 中国国航 航班 机票 行程单',
    'china-southern': '南航 南方航空 航班 机票 行程单',
    'ctrip-trips': '携程 行程 机票 酒店 确认单',
    'ctrip-wendao': '携程 问道 机票 酒店 攻略',
    'qunar': '去哪儿 机票 酒店 确认单',
    'tongcheng': '同程 商旅 行程 确认单',
    'fliggy': '飞猪 flyai 机票 酒店 比价',
    'rollinggo-hotel': 'rollinggo 酒店 房价',
    'didi-ride': '滴滴 打车 叫车 出行',
    'hellobike-hitch': '哈啰 顺风车 打车 出行',
    'dida-chuxing': '嘀嗒 顺风车 行程 出行',
    'eastmoney': '东方财富 妙想 股票 基金 研报',
    'futu-cloud': '富途 股票 行情 持仓',
    'finance-local': '行情 股票 财报 akshare financemcp',
    'qichacha': '企查查 企业 工商 司法 股权',
    'tianyancha': '天眼查 企业 工商 股权 尽调',
  };

  function classify(entry) {
    const id = String(entry.id || '');
    let tier = 'community';
    if (OFFICIAL_IDS.has(id)) tier = 'official';
    else if (LOCAL_OFFLINE_IDS.has(id)) tier = 'localOffline';

    const category = CATEGORY_MAP[id] || 'socialMedia';
    const tierInfo = TIER_META[tier];
    const catInfo = CATEGORY_META[category];
    const searchBlob = [
      id,
      entry.name || '',
      entry.scope || '',
      tierInfo.label,
      tierInfo.pillLabel,
      catInfo.label,
      catInfo.keywords,
      EXTRA_KEYWORDS[id] || '',
    ].join(' ').toLowerCase();

    return { entry, tier, category, tierInfo, catInfo, searchBlob };
  }

  const listEl = document.querySelector('#list');
  const formEl = document.querySelector('#share');
  const refreshButton = document.querySelector('#refresh');
  const statusEl = document.querySelector('#status');
  const searchInput = document.querySelector('#search');
  const clearSearchBtn = document.querySelector('#clear-search');
  const allPills = Array.from(document.querySelectorAll('.pill'));

  let catalog = [];
  let activeTier = 'all';
  let activeCategory = 'all';
  let searchQuery = '';

  function updatePillCounts() {
    const total = catalog.length;
    const tierCounts = { official: 0, localOffline: 0, community: 0 };
    const catCounts = { office: 0, mapsTravel: 0, commerceLife: 0, socialMedia: 0, financeBills: 0, smartHealth: 0 };
    for (const item of catalog) {
      tierCounts[item.tier] = (tierCounts[item.tier] || 0) + 1;
      catCounts[item.category] = (catCounts[item.category] || 0) + 1;
    }
    for (const btn of allPills) {
      const ftype = btn.dataset.filterType;
      const val = btn.dataset.value;
      if (ftype === 'all') {
        btn.textContent = `全部 (${total})`;
      } else if (ftype === 'tier') {
        btn.textContent = `${TIER_META[val].pillLabel} (${tierCounts[val] || 0})`;
      } else if (ftype === 'category') {
        btn.textContent = `${CATEGORY_META[val].label} (${catCounts[val] || 0})`;
      }
    }
  }

  function syncPillStates() {
    for (const btn of allPills) {
      const ftype = btn.dataset.filterType;
      const val = btn.dataset.value;
      let on = false;
      if (ftype === 'all') on = activeTier === 'all' && activeCategory === 'all';
      else if (ftype === 'tier') on = activeTier === val;
      else if (ftype === 'category') on = activeCategory === val;
      btn.classList.toggle('active', on);
      btn.setAttribute('aria-pressed', on ? 'true' : 'false');
    }
  }

  function render() {
    syncPillStates();
    const terms = searchQuery.trim().toLowerCase().split(/\s+/).filter(Boolean);
    clearSearchBtn.hidden = searchQuery.length === 0;

    const filtered = catalog.filter((item) => {
      if (activeTier !== 'all' && item.tier !== activeTier) return false;
      if (activeCategory !== 'all' && item.category !== activeCategory) return false;
      for (const term of terms) {
        if (!item.searchBlob.includes(term)) return false;
      }
      return true;
    });

    if (catalog.length > 0) {
      statusEl.textContent = filtered.length === catalog.length
        ? `共 ${catalog.length} 个连接器`
        : `显示 ${filtered.length} / ${catalog.length} 个连接器`;
    }

    listEl.replaceChildren();
    if (filtered.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'empty-state';
      const msg = document.createElement('p');
      msg.textContent = '没有找到匹配的连接器，试试更换关键词或重置筛选条件。';
      const resetBtn = document.createElement('button');
      resetBtn.type = 'button';
      resetBtn.textContent = '重置筛选';
      resetBtn.onclick = () => {
        activeTier = 'all';
        activeCategory = 'all';
        searchQuery = '';
        searchInput.value = '';
        render();
      };
      empty.append(msg, resetBtn);
      listEl.append(empty);
      return;
    }

    const frag = document.createDocumentFragment();
    for (const item of filtered) {
      const { entry, tierInfo, catInfo } = item;
      const card = document.createElement('article');

      const meta = document.createElement('div');
      meta.className = 'card-meta';

      const tierBadge = document.createElement('span');
      tierBadge.className = `badge ${tierInfo.badgeClass}`;
      tierBadge.textContent = tierInfo.label;

      const catTag = document.createElement('span');
      catTag.className = 'cat-tag';
      catTag.textContent = catInfo.label;

      const idTag = document.createElement('span');
      idTag.className = 'card-id';
      idTag.textContent = entry.id;

      meta.append(tierBadge, catTag, idTag);

      const title = document.createElement('h2');
      title.textContent = entry.name;

      const scope = document.createElement('p');
      scope.textContent = entry.scope;

      const links = document.createElement('div');
      links.className = 'card-links';
      for (const [ext, caption, cls] of [
        ['zip', '下载指南脚本包 ↓', ''],
        ['json', '下载 JSON ↓', 'secondary-link'],
      ]) {
        if (ext === 'zip' && entry.hasKit === false) continue;
        const link = document.createElement('a');
        link.href = 'packages/' + encodeURIComponent(entry.id) + '.' + ext;
        link.textContent = caption;
        if (cls) link.className = cls;
        link.download = '';
        links.append(link);
      }

      card.append(meta, title, scope, links);
      frag.append(card);
    }
    listEl.append(frag);
  }

  for (const btn of allPills) {
    btn.addEventListener('click', () => {
      const ftype = btn.dataset.filterType;
      const val = btn.dataset.value;
      if (ftype === 'all') {
        activeTier = 'all';
        activeCategory = 'all';
      } else if (ftype === 'tier') {
        activeTier = activeTier === val ? 'all' : val;
      } else if (ftype === 'category') {
        activeCategory = activeCategory === val ? 'all' : val;
      }
      render();
    });
  }

  searchInput.addEventListener('input', () => {
    searchQuery = searchInput.value;
    render();
  });

  clearSearchBtn.addEventListener('click', () => {
    searchQuery = '';
    searchInput.value = '';
    searchInput.focus();
    render();
  });

  async function refresh() {
    const res = await fetch('index.json', { cache: 'no-store' });
    if (!res.ok) throw new Error('HTTP ' + res.status);
    const entries = await res.json();
    catalog = Array.isArray(entries) ? entries.map(classify) : [];
    updatePillCounts();
    render();
  }

  refreshButton.onclick = async () => {
    refreshButton.disabled = true;
    try {
      await refresh();
    } catch {
      statusEl.textContent = '';
      listEl.textContent = '目录暂时不可用，请稍后刷新。';
    } finally {
      refreshButton.disabled = false;
    }
  };
  refreshButton.click();

  formEl.onsubmit = async (e) => {
    e.preventDefault();
    const out = formEl.querySelector('output');
    const button = formEl.querySelector('button');
    button.disabled = true;
    try {
      const response = await fetch('share', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(Object.fromEntries(new FormData(formEl))),
      });
      if (!response.ok) throw Error();
      const ticket = (await response.json()).ticket;
      formEl.reset();
      out.textContent = '已提交审核 · ' + ticket;
    } catch {
      out.textContent = '未提交，请检查字数、链接、敏感内容或稍后再试。';
    } finally {
      button.disabled = false;
    }
  };
})();
