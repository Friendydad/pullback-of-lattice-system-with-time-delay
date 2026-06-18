"""
preprocess.py
把 LaTeX 源文件（主文件 + 所有 include 子文件）中的公式 label/eqref
转换为 pandoc-crossref 能识别的格式，输出扁平化的单个 tex 文件供 pandoc 使用。

转换规则：
  \beq\label{foo}  ...\eeq
  ->  \begin{equation}\label{foo} ...\end{equation}
  ->  展开后把 \label 移出，并在 \end{equation} 后加 {#eq:foo}

  \eqref{foo} -> [@eq:foo]
"""

import re
import os

def expand_includes(main_path):
    """递归展开 \\include{...} 和 \\input{...}，返回合并后的文本"""
    base_dir = os.path.dirname(main_path)

    with open(main_path, encoding='utf-8') as f:
        text = f.read()

    def replacer(m):
        cmd = m.group(1)   # include 或 input
        rel = m.group(2)   # 文件路径（无扩展名或有扩展名）
        # 尝试加 .tex
        candidates = [rel, rel + '.tex']
        for c in candidates:
            full = os.path.join(base_dir, c)
            if os.path.exists(full):
                sub = expand_includes(full)
                return '\n% === included: ' + c + ' ===\n' + sub + '\n% === end: ' + c + ' ===\n'
        # 找不到则保留原样
        return m.group(0)

    text = re.sub(r'\\(include|input)\{([^}]+)\}', replacer, text)
    return text


def process(main_path, output_path):
    # 第一步：展开所有 include
    text = expand_includes(main_path)

    # 第二步：展开 \beq / \eeq，但跳过 \newcommand 定义行
    lines = text.split('\n')
    new_lines = []
    for line in lines:
        # 跳过 \newcommand{\beq} 或 \newcommand{\eeq} 定义行，直接移除（pandoc 不需要）
        if re.search(r'\\newcommand\s*\{\\beq\}', line) or re.search(r'\\newcommand\s*\{\\eeq\}', line):
            continue  # 删除宏定义，pandoc 不需要
        line = line.replace(r'\beq', r'\begin{equation}')
        line = line.replace(r'\eeq', r'\end{equation}')
        new_lines.append(line)
    text = '\n'.join(new_lines)

    # 第三步：把 \begin{equation}...\label{foo}...\end{equation}
    # 转换为 \begin{equation}...\end{equation} 后接 {#eq:foo}
    def eq_replacer(m):
        content = m.group(1)
        # 提取 label
        lbl_match = re.search(r'\\label\{([^}]+)\}', content)
        if lbl_match:
            lbl = lbl_match.group(1)
            inner = re.sub(r'\s*\\label\{[^}]+\}', '', content)
            return r'\begin{equation}' + inner + r'\end{equation}' + '\n{#eq:' + lbl + '}'
        else:
            return r'\begin{equation}' + content + r'\end{equation}'

    text = re.sub(
        r'\\begin\{equation\}(.*?)\\end\{equation\}',
        eq_replacer,
        text,
        flags=re.DOTALL
    )

    # 第四步：处理 \[ ... \label{foo} ... \] 形式（带 label 的无编号公式，转为有编号）
    def bracket_replacer(m):
        content = m.group(1)
        lbl_match = re.search(r'\\label\{([^}]+)\}', content)
        if lbl_match:
            lbl = lbl_match.group(1)
            inner = re.sub(r'\s*\\label\{[^}]+\}', '', content)
            return r'\begin{equation}' + inner + r'\end{equation}' + '\n{#eq:' + lbl + '}'
        else:
            return r'\[' + content + r'\]'

    text = re.sub(
        r'\\\[(.*?)\\\]',
        bracket_replacer,
        text,
        flags=re.DOTALL
    )

    # 第五步：\eqref{foo} -> [@eq:foo]
    text = re.sub(r'\\eqref\{([^}]+)\}', r'[@eq:\1]', text)

    # 第六步：移除 style/swjtu 的 \usepackage 引用（pandoc 无法解析，会报 warning）
    # 保留其他 usepackage
    # text = re.sub(r'\\usepackage(\[.*?\])?\{style/swjtu\}', '', text, flags=re.DOTALL)

    with open(output_path, 'w', encoding='utf-8') as f:
        f.write(text)

    print(f'预处理完成 -> {output_path}')

    # 统计转换数量
    eq_labels = re.findall(r'\{#eq:', text)
    eq_refs = re.findall(r'\[@eq:', text)
    print(f'  方程标签 (#eq:): {len(eq_labels)} 个')
    print(f'  方程引用 (@eq:): {len(eq_refs)} 个')


if __name__ == '__main__':
    process(
        r'd:\thesis\SWJTU_Bachelor_Thesis.tex',
        r'd:\thesis\SWJTU_Bachelor_Thesis_pandoc.tex'
    )
