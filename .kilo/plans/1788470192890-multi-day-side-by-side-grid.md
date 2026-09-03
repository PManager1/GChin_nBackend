# Multi-Day Side-by-Side Grid Layout

## Goal
Restore the availability page to display 4 days side-by-side in a horizontal grid instead of stacked vertically.

## Affected File
`lib/udo_web/live/availability/availability_live.ex` — the `render/1` function (lines ~284-379)

## Changes

### 1. Wrap day cards in a 4-column grid
**Current (line ~285):**
```heex
<div class="space-y-6">
  <%= for {d, v_idx} <- Enum.with_index(Enum.slice(@dates, @start, @visible_count)) do %>
    <% idx = @start + v_idx %>
    <div class="rounded-2xl border border-gray-200 bg-white p-6 w-full">
```

**Replace with:**
```heex
<div class="grid grid-cols-1 md:grid-cols-4 gap-6">
  <%= for {d, v_idx} <- Enum.with_index(Enum.slice(@dates, @start, @visible_count)) do %>
    <% idx = @start + v_idx %>
    <div class="rounded-2xl border border-gray-200 bg-white p-6">
```

- `grid grid-cols-1 md:grid-cols-4` — 1 column on mobile, 4 columns on medium+ screens
- `gap-6` — consistent spacing between columns
- Remove `w-full` from the card div (grid controls the width)

### 2. Vertical slot stacks inside each day card
**Current (line ~308):**
```heex
<div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
```

**Replace with:**
```heex
<div class="space-y-3">
```

- `space-y-3` stacks all time slot cards in a single vertical column
- Removes the 2-column split that was previously applied on small screens

### 3. No other changes needed
- Card design (rounded-2xl, border, bg-white, p-6) stays intact
- Orange active border (`border-orange-500 bg-orange-50`) stays intact
- Selection counter per day (`slot_count_for_day/3`) stays intact
- Checkmark indicators stay intact
- Navigation (prev/next day buttons) stays intact
- Default capacity form and save button stay intact

## Validation
- On mobile (`< md`): each day card takes full width, stacked vertically
- On tablet/desktop (`>= md`): 4 day cards appear side-by-side
- Each day's time slots stack vertically in a single column
- All interactive elements (toggle, capacity input, checkmark) continue to work
