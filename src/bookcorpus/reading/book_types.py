"""阅读视角与书型工具策略映射：将人账学科标签映射为《如何阅读一本书》6+1 阅读策略。"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from typing import Any

DEFAULT_READ_TYPE = "social"


@dataclass(frozen=True)
class BlueprintHint:
    """书型推荐图表蓝图元信息。"""

    blueprint: str
    label: str
    description: str


@dataclass(frozen=True)
class ExtensionHint:
    """书型专属扩展伴读动作元信息。"""

    action: str
    label: str
    hint: str
    cross_search: bool = False


@dataclass(frozen=True)
class PostToolHint:
    """读后阶段保留的全章按需工具入口。"""

    kind: str  # "diagram" | "extension"
    key: str  # blueprint name or extension action
    label: str


@dataclass(frozen=True)
class ReadProfileMeta:
    """某一类阅读策略的规则、置顶蓝图、扩展动作与三态伴读文案配置。"""

    read_type: str
    name: str
    adler_category: str
    goal: str
    blueprints: tuple[BlueprintHint, ...]
    extensions: tuple[ExtensionHint, ...]
    post_tools: tuple[PostToolHint, ...] = ()
    debunked_label: str = "误区澄清"
    debunked_badge: str = "作者实证"
    uncertain_label: str = "作者没下死话的地方"
    tensions_label: str = "核心张力"
    tensions_hint: str = "确有核心张力或立场冲突时写 1–3 组，纯概念分类或无冲突可返回 []"
    tensions_title_hint: str = "张力标题，如：① A vs B"
    tensions_deadlock_hint: str = "核心两难或结论"
    people_label: str = "出场人物"
    term_badge: str = "背景与术语"
    questions_badge: str = "先想再读"
    show_core_thesis: bool = False
    show_evidence_note: bool = False
    core_thesis_label: str = "核心论点"
    core_thesis_hint: str = "1–2句（≤90字），概括本章到底想证明什么（前提 → 机制 → 结论）"
    evidence_note_label: str = "证据与方法"
    evidence_method_label: str = "主要证据与方法"
    evidence_limits_label: str = "识别与样本局限"
    evidence_method_hint: str = (
        "≤75字，标明本章主要依赖哪类证据与方法（宏观统计/田野访谈/历史比较/政策文本/思辨推演等）"
    )
    evidence_limits_hint: str = "≤65字，1–2条最关键的识别偏差、样本/地域局限或时代前提（无则 []）"
    term_bg_hint: str = "生僻专名、背景术语、缩略语或典故等需要扫障的词"
    action_examples: str = "提出问题/概念界定/推进论证/案例举证/反例限定/收束总结"
    people_hint: str = "本章实际出场或被重点讨论的核心人物/关键群体（4–8 位）"
    extra_rule: str = ""


READ_PROFILES: dict[str, ReadProfileMeta] = {
    "practical": ReadProfileMeta(
        read_type="practical",
        name="实用型书",
        adler_category="1. 实用型书",
        goal="锁定「目的 → 手段 → 成立条件 → 避坑边界」，提炼可执行 SOP、条件决策与失效复盘",
        blueprints=(
            BlueprintHint("flow_swimlane", "执行步骤", "提炼可复用的先后执行步骤与避坑门禁"),
            BlueprintHint("decision_tree", "决策树", "明确什么场景用哪一招与止损红线"),
            BlueprintHint("quadrant_matrix", "优先级四象限", "精选高杠杆动作并标明行动口诀"),
        ),
        extensions=(
            ExtensionHint("checklist", "自检清单", "按启动前、执行中、踩坑红线三区提纯可勾选清单"),
            ExtensionHint("failure_postmortem", "反例与失效复盘", "拆解书内反面案例、常见执行误区与纠偏动作"),
        ),
        post_tools=(
            PostToolHint("extension", "checklist", "自检清单"),
            PostToolHint("diagram", "decision_tree", "决策树"),
        ),
        debunked_label="常见误区",
        debunked_badge="反例警示",
        uncertain_label="适用边界与待验证处",
        tensions_label="",
        tensions_hint="实用型书无需强造对决，返回空数组 []",
        people_label="核心主体 / 角色",
        term_badge="术语与工具",
        term_bg_hint="专业术语、指标缩略语、工具名或行业黑话等需要扫障的词",
        action_examples="定义目标/步骤拆解/决策分流/案例复盘/避坑警示/收束总结",
        people_hint="本章涉及的核心案例主体、角色或代表人物（无具体人物则返回 []）",
    ),
    "literature": ReadProfileMeta(
        read_type="literature",
        name="想象文学",
        adler_category="2. 想象文学",
        goal="重沉浸与体验：把握叙事张力、人物阵营、舞台/空间动线、伏笔视角与细读意象",
        blueprints=(
            BlueprintHint("tension_curve", "叙事张力曲线", "提炼 6–9 个关键戏剧节拍与情绪起伏"),
            BlueprintHint("relation_graph", "人物与阵营图谱", "按阵营分群展示核心人物关系、不对称信息与变化"),
            BlueprintHint("spatial_route", "空间与舞台动线", "自适应二维地点动线或封闭舞台调度图"),
        ),
        extensions=(
            ExtensionHint(
                "narrative_clues",
                "叙事视角与伏笔线索",
                "梳理视角切换、时间结构、草蛇灰线与信息差（严禁剧透）",
            ),
            ExtensionHint(
                "imagery",
                "意象、潜台词与细读",
                "分三区提纯核心意象、舞台潜台词与声景名句细读",
            ),
        ),
        post_tools=(
            PostToolHint("diagram", "relation_graph", "人物关系"),
            PostToolHint("extension", "imagery", "意象与细读"),
        ),
        debunked_label="误读提醒",
        debunked_badge="文本依据",
        uncertain_label="留白与未解处",
        tensions_label="核心冲突",
        tensions_hint="戏剧/小说有真实人物或价值冲突时写 1–3 组，抒情诗或散文无明显冲突返回 []",
        tensions_title_hint="冲突标题，如：① A vs B",
        tensions_deadlock_hint="冲突焦点或未解张力",
        term_badge="背景与典故",
        questions_badge="默认不剧透",
        term_bg_hint="典故、方言旧词、器物名、地名或时代文化背景词",
        action_examples="铺陈起势/视角切换/冲突升级/伏笔埋设/意象呼应/情绪骤转/留白收束",
        people_hint=(
            "正文实际出场或直接对话的角色（4–8 位，严禁剧透后续命运）；"
            "不含译注人物与仅作论据顺带提及的历史/文学典故，无则 []"
        ),
        extra_rule="严禁剧透本章之后尚未揭晓的真凶、秘密、结局或反转，所有分析严格限定在本章原文范围内。",
    ),
    "history": ReadProfileMeta(
        read_type="history",
        name="历史书",
        adler_category="3. 历史书",
        goal="多线并行时空对照、权力阵营拆解、历史因果演进与跨史家视角比对",
        blueprints=(
            BlueprintHint("parallel_timeline", "时间轴", "按时间顺次梳理本章节点；多方并行时自动分泳道对照"),
            BlueprintHint("power_hierarchy", "权力与阵营结构", "拆解中枢、派系、盟友、敌对与制度约束"),
            BlueprintHint("spatial_route", "地理与空间态势", "展示真实地理方位、行军动线与地缘格局"),
            BlueprintHint("historical_causality", "历史因果演进图", "拆解深层结构、触发事件、催化机制与转折"),
        ),
        extensions=(
            ExtensionHint(
                "historical_dossier",
                "人物与名物档案",
                "速查本章核心人物阵营与官制、条约、名物术语",
                cross_search=False,
            ),
            ExtensionHint(
                "compare_context",
                "他书对照",
                "检索本地书库其他书的相关段落，对照印证、分歧与本章视角边界",
                cross_search=True,
            ),
        ),
        post_tools=(
            PostToolHint("diagram", "parallel_timeline", "时间轴"),
            PostToolHint("extension", "compare_context", "他书对照"),
        ),
        debunked_label="史料辨伪",
        debunked_badge="作者实证",
        uncertain_label="作者没下死话的地方",
        tensions_label="核心张力对决",
        tensions_hint="确有权力/史观/路径对决时写 2–4 组，无则 []",
        tensions_title_hint="对决标题，如：① A vs B",
        tensions_deadlock_hint="共同困局或史论结论",
        term_badge="背景与典故",
        questions_badge="默认不剧透",
        term_bg_hint="生僻历史名词、官制、典故、年号等需要扫障的词",
        action_examples="立论/冲突推进/反事实推演/史料证伪/结构溯源/历史镜像/首尾回扣",
        people_hint="本章实际出场或被重点讨论的核心人物/关键群体（4–8 位）",
    ),
    "science": ReadProfileMeta(
        read_type="science",
        name="科学与数学",
        adler_category="4. 科学与数学",
        goal="理清公理/观测推导、临界相变与真实参数响应、物理/演化机制、核心词典与适用边界",
        blueprints=(
            BlueprintHint("derivation_dag", "公理-定理推导图", "广度汇流拆解前提/观测如何推出定理或科学结论"),
            BlueprintHint("sensitivity_chart", "临界条件与参数响应图", "呈现定性相变阈值区间或真实定量参数响应"),
            BlueprintHint("system_flow", "机制与装置流图", "拆解物理过程、实验装置或演化迭代机制"),
        ),
        extensions=(
            ExtensionHint("concept_glossary", "核心概念与公式词典", "速查核心科学概念、符号量纲、直觉类比与精确定义"),
            ExtensionHint("boundary_check", "演进与适用边界", "分三区梳理旧认知推翻、直观类比与极端失效条件"),
        ),
        post_tools=(
            PostToolHint("diagram", "derivation_dag", "推导链"),
            PostToolHint("diagram", "sensitivity_chart", "临界与参数"),
        ),
        debunked_label="旧说澄清",
        debunked_badge="科学依据",
        uncertain_label="适用边界与未解处",
        tensions_label="",
        tensions_hint="科学推导章无需硬凑对决，返回空数组 []",
        people_label="涉及学者 / 团队",
        term_badge="术语与符号",
        show_core_thesis=True,
        show_evidence_note=True,
        core_thesis_label="核心结论 / 规律",
        core_thesis_hint="1–2句（≤90字），概括本章最终推出的科学结论、定理或物理规律（勿写推导流水账）",
        evidence_note_label="理想化前提与检验依据",
        evidence_method_label="关键前提与检验方式",
        evidence_limits_label="成立条件与失效边界",
        evidence_method_hint="≤75字，点明本章依赖哪些理想化前提/公理与检验方式（观测/实验/思想实验/数学推导等）",
        evidence_limits_hint="≤65字，1–2条会让上述结论失效或需修正的极端条件/近似假设（无则 []）",
        term_bg_hint=(
            "前置物理/数学/工程专有术语、实验装置专名、符号公式（如 ΔS≥0、F=ma）或物理常数；"
            "严禁收录分子、蒸汽机、惩罚、减刑、井字棋、猜硬币、我的手表等日常常识词或普通短语"
        ),
        action_examples="提出问题/公理假设/观测举证/推导展开/临界分析/实验验证/边界收束",
        people_hint=(
            "实质推进理论、实验或工程的学者、学派或研究团队（纯公式/概念无人物则返回 []）；"
            "不含顺带引用的非科学历史人物或文学典故"
        ),
        extra_rule="涉及数值、单位与公式必须忠实于原文，严禁编造原文没有的定量结果或推导结论。",
    ),
    "philosophy": ReadProfileMeta(
        read_type="philosophy",
        name="哲学书",
        adler_category="5. 哲学书",
        goal="抠紧作者专属词义边界，剥离前提 → 推论 → 结论、批判谱系、论战交锋与反例边界",
        blueprints=(
            BlueprintHint("argument_map", "论证逻辑树", "剥离核心论点、并行前提、推论与潜在反驳"),
            BlueprintHint("term_contrast", "词义辨析双栏表", "对比日常汉语直觉与作者专属定义（附原词）"),
            BlueprintHint("lineage_dag", "批判谱系图", "呈现思想家、学派之间的继承、改造与批判关系"),
        ),
        extensions=(
            ExtensionHint("sparring_dossier", "学术交锋档案", "拆解核心论战交锋并剖析经典思想实验与隐喻"),
            ExtensionHint("counterexample_lab", "反例与现实检验", "揪出隐含前提、构造极端反例并检验当代适用边界"),
        ),
        post_tools=(
            PostToolHint("diagram", "argument_map", "论证树"),
            PostToolHint("diagram", "lineage_dag", "思想谱系"),
            PostToolHint("diagram", "term_contrast", "词义辨析"),
        ),
        debunked_label="常见误读",
        debunked_badge="论证辨析",
        uncertain_label="作者未定论与留白",
        tensions_label="核心论辩",
        tensions_hint=(
            "确有实质思想/学派/命题交锋时写 1–3 组；"
            "勿把“地位衰落但影响仍大”等两面并存或普通并列硬凑成对决，纯词典或考据无交锋返回 []"
        ),
        tensions_title_hint="论辩标题，如：① A vs B",
        tensions_deadlock_hint="核心分歧或结论",
        people_label="涉及思想家 / 学派",
        term_badge="原词与背景",
        show_core_thesis=True,
        show_evidence_note=True,
        core_thesis_label="核心命题 / 立场",
        core_thesis_hint="1–2句（≤90字），概括作者本章到底立了什么核心命题与立场（勿写成章节目录）",
        evidence_note_label="论证路径与隐含前提",
        evidence_method_label="主要论证方式 / 思想实验",
        evidence_limits_label="隐含前提与潜在反驳",
        evidence_method_hint="≤75字，点明本章主要靠哪些论证路径、概念辨析、经典文本考据或思想实验立论",
        evidence_limits_hint="≤65字，1–2条最关键的隐含未言明前提、潜在反例或适用边界（无则 []）",
        term_bg_hint="外文/古文短词术语（不收整句引文）、哲学史专名、学派名或作者特定技术术语；排除自然科学、科学方法、金饭碗等常见学科/日常词",
        action_examples="概念界定/提出论点/前提铺设/反驳靶子/思想实验/论证推进/边界收束",
        people_hint="本章实际讨论的思想家、论敌、神话原型或哲学学派（4–8 位，纯词条无焦点人物则 []）",
    ),
    "social": ReadProfileMeta(
        read_type="social",
        name="社会科学",
        adler_category="6. 社会科学",
        goal="以议题为中心：厘清混杂术语、多变量因果反馈与跨作者对照",
        blueprints=(
            BlueprintHint("causal_loop", "因果回路", "标出 + / - 反馈、滞后与锁定回路"),
            BlueprintHint("concept_matrix", "跨学派概念矩阵", "对照不同学派与政策立场对同一概念的界定分歧"),
            BlueprintHint("metric_chart", "实证数据", "还原原文真实统计数字，纯定性章节诚实退场"),
        ),
        extensions=(
            ExtensionHint(
                "method_audit",
                "方法与样本局限",
                "识别本章研究方法、因果识别偏差与后续演进边界，并联动书库跨书综述",
                cross_search=True,
            ),
            ExtensionHint(
                "actor_incentives",
                "行动者激励与博弈",
                "拆解各方利益主体的目标激励、约束条件与博弈策略",
            ),
        ),
        post_tools=(
            PostToolHint("diagram", "causal_loop", "因果回路"),
            PostToolHint("diagram", "metric_chart", "实证数据"),
            PostToolHint("extension", "compare_context", "他书对照"),
        ),
        debunked_label="误区澄清",
        debunked_badge="作者辨析",
        uncertain_label="作者没下死话的地方",
        tensions_label="核心张力",
        tensions_hint="确有制度/立场/因果两难张力时写 1–3 组；单纯概念分类对比不硬凑，无则 []",
        people_label="关键行动者 / 学者",
        term_badge="制度与背景",
        show_core_thesis=True,
        show_evidence_note=True,
        term_bg_hint="特定制度名、专有经济/政治/法律/心理术语、缩略语或时代背景词",
        action_examples="界定问题/机制拆解/数据举证/案例对照/制度分析/局限提示/首尾回扣",
        people_hint="本章核心行动者/利益主体（写明激励与约束）或被重点引述的学者（写明核心主张）（4–8 位）",
    ),
    "visual": ReadProfileMeta(
        read_type="visual",
        name="图册与视觉",
        adler_category="补充类（图册与设定集）",
        goal="建立构图元素、文物/工艺原型与时代流派索引",
        blueprints=(BlueprintHint("element_matrix", "构图元素索引表", "整理视觉维度、原型出处与美术气氛"),),
        extensions=(ExtensionHint("craft_notes", "工艺流派考据", "补足图注背后缺少的年代、技法与源流背景"),),
        debunked_label="常见误读",
        debunked_badge="图注依据",
        uncertain_label="图注缺失与待考处",
        tensions_label="",
        tensions_hint="图册与设定集无需强造对决，返回空数组 []",
        people_label="画师 / 工艺与题材",
        term_badge="技法与名词",
        term_bg_hint="技法名、材料名词、流派名、器物或典故词",
        action_examples="主题交代/图注梳理/技法点拨/源流考据/细节对照",
        people_hint="本章涉及的画师、工匠、流派代表或题材角色（无具体人物则返回 []）",
        extra_rule="当前仅提供文字与图注，未输入图片像素；严禁臆造画面配色、笔触或构图细节。",
    ),
}

LITERATURE_SUBKIND_HINTS: dict[str, str] = {
    "fiction": "小说：宜把握情节连贯与人物命运演变，先沉浸再结构复盘。",
    "drama": "戏剧：把文本还原为舞台，留意人物动作、停顿神态与潜台词。",
    "poetry": "抒情诗：先连读捕获全篇基调，再重音体会高频意象与节奏冲突。",
    "essay": "散文随笔（边界体裁）：默认按文学意象与抒情结构伴读，亦可一键切为「历史书」或「哲学书」。",
}

_PRACTICAL_SUBJECT1 = {"商业与管理", "生活与实用", "写作与编剧"}
_PRACTICAL_TECH_SUB2 = {"计算机与技术", "工程与制造"}
_PRACTICAL_GAME_SUB2 = {"游戏设计", "开发与工程", "攻略与资料"}

_LIT_FICTION_SUB2 = {"严肃文学小说", "类型小说", "网络文学", "儿童与青少年文学"}

_HISTORY_TECH_ART_SUB2 = {"美术史", "佛教美术"}
_HISTORY_SOCIAL_SUB2 = {"历史", "人类学与考古"}

_SCIENCE_SUB2 = {"数学与统计", "物理与天文", "生命与医学", "科普", "不细分", ""}

_PHILOSOPHY_SUB2 = {"思想与哲学", "宗教与神话"}

_SOCIAL_SUB2 = {"社会与经济", "政治与法律", "心理与认知", "语言与文字", "不细分", ""}

_VISUAL_ART_SUB2 = {"绘画与概念设计", "摄影", "设计", "书法篆刻"}


def _clean_pair(subjects: list[str] | tuple[str, ...] | None) -> tuple[str, str]:
    items = [str(item or "").strip() for item in (subjects or []) if str(item or "").strip()]
    sub1 = items[0] if items else ""
    sub2 = items[1] if len(items) > 1 else ""
    return sub1, sub2


def _infer_pair(subjects: list[str] | tuple[str, ...] | None) -> tuple[str, str, str]:
    sub1, sub2 = _clean_pair(subjects)

    if sub1 in _PRACTICAL_SUBJECT1:
        return "practical", "", ""
    if sub1 == "科学技术":
        if sub2 in _PRACTICAL_TECH_SUB2:
            return "practical", "", ""
        if sub2 in _SCIENCE_SUB2:
            return "science", "", ""
        return "science", "", ""
    if sub1 == "游戏":
        if sub2 == "设定集与美术集":
            return "visual", "", ""
        if sub2 in _PRACTICAL_GAME_SUB2:
            return "practical", "", ""
        return "social", "", ""
    if sub1 == "文学":
        if sub2 == "戏剧":
            return "literature", "drama", ""
        if sub2 == "诗歌":
            return "literature", "poetry", ""
        if sub2 == "散文随笔":
            return (
                "literature",
                "essay",
                "散文随笔常兼有纪实或哲思气质；当前默认「想象文学」，可在上方切换「历史书」或「哲学书」。",
            )
        if sub2 in _LIT_FICTION_SUB2 or not sub2 or sub2 == "不细分":
            return "literature", "fiction", ""
        return "literature", "fiction", ""
    if sub1 == "建筑与古迹":
        return "history", "", ""
    if sub1 == "艺术与图像":
        if sub2 in _HISTORY_TECH_ART_SUB2:
            return "history", "", ""
        if sub2 in _VISUAL_ART_SUB2 or not sub2 or sub2 == "不细分":
            return "visual", "", ""
        return "visual", "", ""
    if sub1 == "影视动画漫画":
        if sub2 == "电影与影史":
            return "history", "", ""
        return "visual", "", ""
    if sub1 == "人文社科":
        if sub2 in _HISTORY_SOCIAL_SUB2:
            return "history", "", ""
        if sub2 in _PHILOSOPHY_SUB2:
            return "philosophy", "", ""
        if sub2 in _SOCIAL_SUB2:
            return "social", "", ""
        return "social", "", ""
    if sub1 == "其他":
        if sub2 == "图册与写真":
            return "visual", "", ""
        return (
            DEFAULT_READ_TYPE,
            "",
            "当前学科未细分或属工具/待归类，暂按「社会科学」通用论证视图展示，可按需手动切换。",
        )
    if sub1 == "拿不准" or not sub1:
        return (
            DEFAULT_READ_TYPE,
            "",
            "该书尚未确定学科分类，默认提供「社会科学」通用阅读视角，可在上方一键切换。",
        )
    return DEFAULT_READ_TYPE, "", ""


def get_profile_spec(read_type: str, sub_kind: str = "") -> dict[str, Any]:
    """返回指定 read_type 的完整前端元数据。"""
    meta = READ_PROFILES.get(read_type) or READ_PROFILES[DEFAULT_READ_TYPE]
    return {
        "read_type": meta.read_type,
        "name": meta.name,
        "adler_category": meta.adler_category,
        "goal": meta.goal,
        "sub_kind": sub_kind,
        "sub_kind_hint": LITERATURE_SUBKIND_HINTS.get(sub_kind, "") if meta.read_type == "literature" else "",
        "blueprints": [asdict(bp) for bp in meta.blueprints],
        "extensions": [asdict(ext) for ext in meta.extensions],
        "post_tools": [asdict(pt) for pt in meta.post_tools],
        "debunked_label": meta.debunked_label,
        "debunked_badge": meta.debunked_badge,
        "uncertain_label": meta.uncertain_label,
        "tensions_label": meta.tensions_label,
        "people_label": meta.people_label,
        "term_badge": meta.term_badge,
        "questions_badge": meta.questions_badge,
        "show_core_thesis": meta.show_core_thesis,
        "show_evidence_note": meta.show_evidence_note,
        "core_thesis_label": meta.core_thesis_label,
        "evidence_note_label": meta.evidence_note_label,
        "evidence_method_label": meta.evidence_method_label,
        "evidence_limits_label": meta.evidence_limits_label,
    }


def companion_prompt_hints(read_type: str = "", sub_kind: str = "") -> dict[str, Any]:
    """返回三态伴读生成 prompt 所需的书型文案提示；空 read_type 返回中性通用提示。"""
    meta = READ_PROFILES.get(str(read_type or "").strip())
    if not meta:
        return {
            "read_type": "",
            "name": "通用",
            "term_bg_hint": "生僻专名、背景术语、缩略语或典故等需要扫障的词",
            "action_examples": "提出问题/概念界定/推进论证/案例举证/反例限定/收束总结",
            "people_hint": "本章实际出场或被重点讨论的核心人物/关键群体（4–8 位）",
            "debunked_label": "误区澄清",
            "uncertain_label": "作者没下死话的地方",
            "tensions_label": "核心张力",
            "tensions_hint": "确有核心张力或立场冲突时写 1–3 组，纯概念分类或无冲突可返回 []",
            "tensions_title_hint": "张力标题，如：① A vs B",
            "tensions_deadlock_hint": "核心两难或结论",
            "show_core_thesis": False,
            "show_evidence_note": False,
            "extra_rule": "",
        }
    sub_hint = LITERATURE_SUBKIND_HINTS.get(sub_kind, "") if meta.read_type == "literature" else ""
    extra = " ".join(part for part in (meta.extra_rule, sub_hint) if part).strip()
    return {
        "read_type": meta.read_type,
        "name": meta.name,
        "term_bg_hint": meta.term_bg_hint,
        "action_examples": meta.action_examples,
        "people_hint": meta.people_hint,
        "debunked_label": meta.debunked_label,
        "uncertain_label": meta.uncertain_label,
        "tensions_label": meta.tensions_label,
        "tensions_hint": meta.tensions_hint,
        "tensions_title_hint": meta.tensions_title_hint,
        "tensions_deadlock_hint": meta.tensions_deadlock_hint,
        "show_core_thesis": meta.show_core_thesis,
        "show_evidence_note": meta.show_evidence_note,
        "core_thesis_hint": meta.core_thesis_hint,
        "evidence_method_hint": meta.evidence_method_hint,
        "evidence_limits_hint": meta.evidence_limits_hint,
        "extra_rule": extra,
    }


def list_read_profiles() -> list[dict[str, Any]]:
    """列出全部 6+1 阅读策略元数据，供前端切换下拉框消费。"""
    return [get_profile_spec(key) for key in READ_PROFILES]


def resolve_read_profile(subjects: list[str] | tuple[str, ...] | None, *, title: str = "") -> dict[str, Any]:
    """根据 book.json 的 subjects（[一级, 二级]）确定性推导阅读策略配置。"""
    sub1, sub2 = _clean_pair(subjects)
    read_type, sub_kind, boundary_hint = _infer_pair(subjects)
    spec = get_profile_spec(read_type, sub_kind=sub_kind)
    spec["ledger_subject"] = f"{sub1} / {sub2}" if sub2 else (sub1 or "未分类")
    spec["boundary_hint"] = boundary_hint
    spec["book_title"] = title
    spec["available_profiles"] = [
        {"read_type": meta.read_type, "name": meta.name, "adler_category": meta.adler_category}
        for meta in READ_PROFILES.values()
    ]
    return spec
