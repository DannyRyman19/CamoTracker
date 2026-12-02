require "spaceship"; require "json"; require "net/http"; require "digest"
Spaceship::ConnectAPI.token = Spaceship::ConnectAPI::Token.create(key_id: ENV["ASC_KEY_ID"], issuer_id: ENV["ASC_ISSUER_ID"], key: File.read(File.expand_path("~/VinewoodVault/AuthKey_5RC4WZYFW9.p8")))
c = Spaceship::ConnectAPI.client.tunes_request_client
dir = ARGV[0]
ex = c.get("v1/apps/6775247927/appEvents", { limit: 20 }).body["data"]
puts "existing: #{ex.map { |e| [e["attributes"]["referenceName"], e["attributes"]["eventState"]] }.inspect}"
abort "an event named Season 1 Reloaded already exists" if ex.any? { |e| e["attributes"]["referenceName"] == "Season 1 Reloaded" }
terr = []; nxt = "v1/territories?limit=200"
r = c.get("v1/territories", { limit: 200 }); terr = r.body["data"].map { |t| t["id"] }
puts "territories #{terr.size}"
body = { data: { type: "appEvents", attributes: {
  referenceName: "Season 1 Reloaded", badge: "MAJOR_UPDATE", deepLink: "mw4camo://mode/current/event/1/104",
  purpose: "APPROPRIATE_FOR_ALL_USERS", primaryLocale: "en-US", priority: "NORMAL",
  territorySchedules: [{ territories: terr, publishStart: "2026-12-03T18:00:00Z", eventStart: "2026-12-03T18:00:00Z", eventEnd: "2027-01-03T18:00:00Z" }]
}, relationships: { app: { data: { type: "apps", id: "6775247927" } } } } }
ev = c.post("v1/appEvents", body).body["data"]
puts "event #{ev["id"]} #{ev["attributes"]["eventState"]}"
File.write("#{dir}/event_id", ev["id"])
texts = JSON.parse(File.read("#{dir}/text.json"))
locs = c.get("v1/appEvents/#{ev["id"]}/localizations", { limit: 50 }).body["data"]
by = locs.to_h { |l| [l["attributes"]["locale"], l["id"]] }
texts.each do |loc, (name, short, long)|
  attrs = { name: name, shortDescription: short, longDescription: long }
  if by[loc]
    c.patch("v1/appEventLocalizations/#{by[loc]}", { data: { type: "appEventLocalizations", id: by[loc], attributes: attrs } })
  else
    l = c.post("v1/appEventLocalizations", { data: { type: "appEventLocalizations", attributes: attrs.merge(locale: loc), relationships: { appEvent: { data: { type: "appEvents", id: ev["id"] } } } } }).body["data"]
    by[loc] = l["id"]
  end
  puts "text #{loc}"
end
File.write("#{dir}/loc_ids.json", JSON.dump(by))
