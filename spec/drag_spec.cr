require "spec"
require "../src/garnet-ui/plugin"
require "../src/garnet-ui/testing"

private alias DragUI = Garnet::UI

# A row: a draggable 100×100 tile, a 100×100 drop target for "assets"
# holding a plain button, and a 100×100 target for files only.
private def drag_row
  root = DragUI::Widgets.panel(DragUI::Style.new(layout: Garnet::Layout::Style.new(width: 300, height: 100, direction: :row)))
  size = DragUI::Style.new(layout: Garnet::Layout::Style.new(width: 100, height: 100))
  tile = DragUI::Widgets.button(style: size)
  folder = DragUI::Widgets.button(style: size)
  inner = DragUI::Widgets.button(style: DragUI::Style.new(layout: Garnet::Layout::Style.new(width: 40, height: 40)))
  folder << inner
  files = DragUI::Widgets.button(style: size)
  root << tile
  root << folder
  root << files
  folder << DragUI::Droppable.new(["assets"], ->(payload : DragUI::DragPayload) { !payload.items.includes?("locked") })
  files << DragUI::Droppable.new([DragUI::DragPayload::FILES])
  {root, tile, folder, inner, files}
end

private def watch_drag(entity : Garnet::Entity) : Array(String)
  seen = [] of String
  state = entity[DragUI::Interactive].state
  {DragUI::EventKind::DragStart, DragUI::EventKind::DragEnter, DragUI::EventKind::DragOver, DragUI::EventKind::DragLeave,
   DragUI::EventKind::Drop, DragUI::EventKind::DragEnd, DragUI::EventKind::Click, DragUI::EventKind::PointerCancel}.each do |kind|
    state.on(kind) do |event|
      items = event.payload.try(&.items.join(",")) || ""
      seen << "#{kind.to_s.underscore}:#{items}#{event.dropped? ? "+dropped" : ""}" if event.current_target.same?(entity)
    end
  end
  seen
end

describe "UI drag and drop" do
  it "drags a payload from a source to the accepting target under the pointer" do
    root, tile, folder, inner, _files = drag_row
    items = ["a", "b"]
    tile << DragUI::Draggable.new(-> { DragUI::DragPayload.new("assets", items, "2 assets").as(DragUI::DragPayload?) })
    driver = DragUI::TestDriver.new(root, 300, 100)
    router = driver.router
    from = watch_drag(tile)
    to = watch_drag(folder)

    router.move(50, 50)
    router.down
    router.move(52, 51) # under the threshold: still a press
    router.drag.should be_nil
    router.move(70, 50)
    drag = router.drag || fail "no drag"
    drag.payload.label.should eq("2 assets")
    drag.target.should be_nil
    router.cursor.should eq(DragUI::CursorShape::Forbidden)
    router.move(150, 50) # over the inner button: the folder is the nearest target
    drag.target.should be(folder)
    folder[DragUI::DragOver]?.should_not be_nil
    router.cursor.should eq(DragUI::CursorShape::Hand)
    router.move(120, 20)
    router.up

    from.should eq(["pointer_cancel:", "drag_start:a,b", "drag_end:a,b+dropped"])
    to.should eq(["drag_enter:a,b", "drag_over:a,b", "drag_over:a,b", "drop:a,b"])
    folder[DragUI::DragOver]?.should be_nil
    inner[DragUI::Interactive].state.pressed?.should be_false
    router.drag.should be_nil
    driver.close
  end

  it "cancels before dismissing an overlay so release cannot commit the old drag" do
    root, tile, folder, _, _ = drag_row
    dismissed = false
    root << DragUI::Dismissible.new(false) { dismissed = true; nil }
    tile << DragUI::Draggable.new(-> { DragUI::DragPayload.new("assets", ["pearl"]).as(DragUI::DragPayload?) })
    driver = DragUI::TestDriver.new(root, 300, 100)
    events = watch_drag(folder)
    driver.router.move(50, 50)
    driver.router.down
    driver.router.move(150, 50)
    driver.router.escape.should be_true
    dismissed.should be_true
    driver.router.drag.should be_nil
    driver.router.up
    folder[DragUI::DragOver]?.should be_nil
    events.should eq(["drag_enter:pearl", "drag_over:pearl", "drag_leave:pearl"])
  ensure
    driver.try(&.close)
  end

  it "cancels when a new frame has detached the source but retains the target" do
    root, tile, folder, _, _ = drag_row
    tile << DragUI::Draggable.new(-> { DragUI::DragPayload.new("assets", ["pearl"]).as(DragUI::DragPayload?) })
    driver = DragUI::TestDriver.new(root, 300, 100)
    events = watch_drag(folder)
    driver.router.move(50, 50)
    driver.router.down
    driver.router.move(150, 50)
    root.delete(tile)
    driver.refresh
    driver.router.drag.should be_nil
    driver.router.up
    events.should_not contain("drop:pearl")
    folder[DragUI::DragOver]?.should be_nil
  ensure
    driver.try(&.close)
  end

  it "skips targets that refuse the payload and cancels with Escape" do
    root, tile, folder, _inner, files = drag_row
    tile << DragUI::Draggable.new(-> { DragUI::DragPayload.new("assets", ["locked"]).as(DragUI::DragPayload?) })
    driver = DragUI::TestDriver.new(root, 300, 100)
    router = driver.router
    from = watch_drag(tile)
    to = watch_drag(folder)
    watch_drag(files).should be_empty

    router.move(50, 50)
    router.down
    router.move(150, 50)
    router.drag.try(&.target).should be_nil
    router.move(250, 50) # files only
    router.drag.try(&.target).should be_nil
    router.escape.should be_true
    router.drag.should be_nil
    router.up
    from.should eq(["pointer_cancel:", "drag_start:locked", "drag_end:locked"])
    to.should be_empty
    driver.close
  end

  it "keeps clicks when the press doesn't move, and drags nothing without a payload" do
    root, tile, _folder, _inner, _files = drag_row
    payload = nil.as(DragUI::DragPayload?)
    tile << DragUI::Draggable.new(-> { payload })
    driver = DragUI::TestDriver.new(root, 300, 100)
    router = driver.router
    seen = watch_drag(tile)
    router.move(50, 50)
    router.down
    router.up
    router.down
    router.move(150, 50)
    router.drag.should be_nil
    router.up
    seen.should eq(["click:"])
    driver.close
  end

  it "drops files from the OS on the target under the pointer" do
    root, _tile, folder, _inner, files = drag_row
    driver = DragUI::TestDriver.new(root, 300, 100)
    router = driver.router
    seen = watch_drag(files)
    router.move(250, 50)
    router.drop_files(["/tmp/a.png", "/tmp/b.png"]).should be_true
    seen.should eq(["drop:/tmp/a.png,/tmp/b.png"])
    folder << DragUI::Droppable.new(["assets"])
    router.move(150, 50)
    router.drop_files(["/tmp/a.png"]).should be_false
    router.drop_files([] of String).should be_false
    driver.close
  end
end
