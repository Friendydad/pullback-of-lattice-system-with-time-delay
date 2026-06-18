-- fix-equations.lua
-- 处理 LaTeX 原生的 \label{} 和 \eqref{} 在 pandoc 转 docx 时的编号与交叉引用

local equation_counter = 0
local chapter_counter = 0
local label_map = {}  -- label -> 编号字符串，如 "1.1"

-- 第一遍：收集所有方程标签和章节号
-- 我们用两遍扫描：先收集，再替换
-- 由于 pandoc Lua filter 是单遍的，我们在 Meta 里做预处理

-- 辅助：从 RawInline/RawBlock 提取 label
local function extract_label(s)
  return s:match("\\label%{([^}]+)%}")
end

-- 计数器：按章节编号，格式为 chapter.eq
local eq_num = 0  -- 全局方程计数（简化：不按章节，直接用全局编号）
-- 如需按章节可扩展

-- 标签 -> 编号映射（在文档被 walk 时填充）
-- 因为单遍 filter，我们先收集再替换，需要两遍 walk

-- ===== 方案：使用全局编号，不按章节 =====
-- 如需 "章.序号" 格式，需要跟踪 \chapter

local labels = {}   -- label -> number string
local eq_index = 0

-- 先遍历一遍，建立 label -> number 映射
local function collect_labels(doc)
  local ch = 0
  local eq_ch = 0  -- 本章内方程序号

  local function walk_block(b)
    if b.t == "Header" and b.level == 1 then
      ch = ch + 1
      eq_ch = 0
    elseif b.t == "RawBlock" then
      -- 查找 \begin{equation}...\label{xxx}
      local lbl = extract_label(b.text)
      if lbl then
        eq_ch = eq_ch + 1
        labels[lbl] = ch .. "." .. eq_ch
      end
    elseif b.t == "Para" or b.t == "Plain" then
      for _, inline in ipairs(b.content) do
        if inline.t == "RawInline" then
          local lbl = extract_label(inline.text)
          if lbl then
            eq_ch = eq_ch + 1
            labels[lbl] = ch .. "." .. eq_ch
          end
        end
      end
    elseif b.content then
      for _, sub in ipairs(b.content) do
        if type(sub) == "table" and sub.t then
          walk_block(sub)
        end
      end
    elseif b.t == "Div" then
      for _, sub in ipairs(b.content) do
        walk_block(sub)
      end
    end
  end

  for _, block in ipairs(doc.blocks) do
    walk_block(block)
  end
end

-- 主 filter：替换 \eqref{} 为编号文本，给方程块加编号
function Pandoc(doc)
  collect_labels(doc)

  local ch = 0
  local eq_ch = 0

  -- 处理 Math 块（DisplayMath）：给它加编号括注
  -- pandoc 把 \begin{equation}...\end{equation} 解析为 Math DisplayMath
  -- 但 \label 信息会丢失，需要从原始 RawBlock 恢复

  -- 重新 walk，替换内容
  local new_blocks = {}

  for _, block in ipairs(doc.blocks) do
    if block.t == "Header" and block.level == 1 then
      ch = ch + 1
      eq_ch = 0
      table.insert(new_blocks, block)

    elseif block.t == "Para" or block.t == "Plain" then
      -- 处理行内的 \eqref
      local new_content = {}
      for _, inline in ipairs(block.content) do
        if inline.t == "RawInline" and (inline.format == "tex" or inline.format == "latex") then
          local text = inline.text
          -- 替换 \eqref{label} 或 \eqref{l1}-\eqref{l2}
          local result = text:gsub("\\eqref%{([^}]+)%}", function(lbl)
            local num = labels[lbl]
            if num then
              return "(" .. num .. ")"
            else
              return "(??)"
            end
          end)
          -- 替换 \ref{label}
          result = result:gsub("\\ref%{([^}]+)%}", function(lbl)
            local num = labels[lbl]
            if num then
              return num
            else
              return "??"
            end
          end)
          if result ~= text then
            -- 有替换，转为 Str
            table.insert(new_content, pandoc.RawInline("latex", result))
          else
            table.insert(new_content, inline)
          end
        else
          table.insert(new_content, inline)
        end
      end
      block.content = new_content
      table.insert(new_blocks, block)

    elseif block.t == "RawBlock" and (block.format == "tex" or block.format == "latex") then
      -- 检查是否含 \label
      local lbl = extract_label(block.text)
      if lbl and labels[lbl] then
        eq_ch = eq_ch + 1
        -- 保留原始块，pandoc 会把它当做 display math
        table.insert(new_blocks, block)
      else
        table.insert(new_blocks, block)
      end

    else
      table.insert(new_blocks, block)
    end
  end

  doc.blocks = new_blocks
  return doc
end

-- 处理行内 Math 中的 \eqref（pandoc 有时把整段放在 RawInline）
function RawInline(el)
  if el.format == "tex" or el.format == "latex" then
    local text = el.text
    local changed = false
    local result = text:gsub("\\eqref%{([^}]+)%}", function(lbl)
      changed = true
      local num = labels[lbl]
      return num and ("(" .. num .. ")") or "(??"  .. lbl .. ")"
    end)
    result = result:gsub("\\ref%{([^}]+)%}", function(lbl)
      changed = true
      local num = labels[lbl]
      return num and num or ("??" .. lbl)
    end)
    if changed then
      return pandoc.RawInline("latex", result)
    end
  end
end
