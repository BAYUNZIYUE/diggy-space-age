-- A stable row hierarchy inside the owner's scroll pane. A refresh patches only changed cells.
local T = require("ui.tokens")
local Style = require("ui.style")
local H = require("ui.helpers")

local DataTable = {}

local function flow(parent, name, direction)
  local f = parent.add { type = "flow", name = name, direction = direction }
  f.style.horizontally_stretchable = true
  if direction == "horizontal" then
    f.style.horizontal_spacing = 0
    f.style.vertical_align = "center"
    f.style.minimal_height = T.height.row
  else
    f.style.vertical_spacing = 0
  end
  return f
end

local function layout_cells(row, columns, header)
  for index, column in ipairs(columns) do
    local cell = row["c" .. index] or H.label(row, "", { name = "c" .. index, wrap = false })
    H.set_width(cell, column.width)
    cell.style.horizontal_align = column.align or "left"
    if not header and column.wrap then cell.style.single_line = false end
    if header then
      cell.caption = column.label
      cell.tooltip = column.label
      cell.style.font = column.header_font or T.font.bold
      Style.color(cell, column.header_color or T.color.text_secondary)
    end
  end
end

function DataTable.create(header_parent, body_parent, columns, empty_text)
  local header = flow(header_parent, "sf_table_header", "horizontal")
  H.separator(header_parent, { top = 0, bottom = 0 })
  local body = flow(body_parent, "sf_table_body", "vertical")
  local empty = H.label(body_parent, empty_text, { name = "sf_table_empty", color = T.color.text_secondary })
  empty.style.minimal_height = 44
  local data = { header = header, body = body, empty = empty }
  DataTable.resize(data, columns)
  return data
end

function DataTable.get(header_parent, body_parent)
  return { header = header_parent.sf_table_header, body = body_parent.sf_table_body, empty = body_parent.sf_table_empty }
end

function DataTable.resize(data, columns)
  layout_cells(data.header, columns, true)
  for _, row in ipairs(data.body.children) do
    layout_cells(row.sf_table_cells, columns)
  end
end

function DataTable.update(data, columns, rows)
  local previous = #data.body.children
  for index, values in ipairs(rows) do
    local wrapper = data.body["row_" .. index]
    if not wrapper then
      wrapper = flow(data.body, "row_" .. index, "vertical")
      layout_cells(flow(wrapper, "sf_table_cells", "horizontal"), columns)
      H.separator(wrapper, { top = 0, bottom = 0 })
    end
    local row = wrapper.sf_table_cells
    for col, value in ipairs(values) do
      local label = row["c" .. col]
      local text = type(value) == "table" and value.text or value
      local tooltip = type(value) == "table" and value.tooltip or nil
      local font = type(value) == "table" and value.font or T.font.body
      local color = type(value) == "table" and value.color or T.color.text_primary
      if label.caption ~= text then label.caption = text end
      if label.tooltip ~= tooltip then label.tooltip = tooltip end
      label.style.font = font
      label.style.font_color = color
    end
  end
  for index = previous, #rows + 1, -1 do
    data.body["row_" .. index].destroy()
  end
  data.empty.visible = #rows == 0
end

return DataTable
