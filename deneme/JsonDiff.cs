#nullable disable
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

/// <summary>
/// Yükseltmeden önceki ve sonraki ayar dosyasını karşılaştırır. Yeni sürümün ekleyebileceği alanlar tek tek incelenmiş listededir
/// (yeni-alanlar.json): bir alan ancak oradaki değerle eklenirse fark sayılmaz; silinen ya da değişen değer her zaman farktır.
/// upgrade-test.ps1 ve UpgradeDataTests aynı kodu ve aynı listeyi kullanır.
/// </summary>
public static class JsonDiff
{
    /// <summary>Beklenmeyen farklar; <paramref name="added"/>: listede olan ve eklenen alanlar.</summary>
    public static List<string> Files(string before, string after, string allowedFile, List<string> added)
    {
        var allowed = JsonNode.Parse(File.ReadAllText(allowedFile))["alanlar"].AsObject();
        var diffs = new List<string>();
        Compare("", JsonNode.Parse(File.ReadAllText(before)), JsonNode.Parse(File.ReadAllText(after)));
        return diffs;

        void Compare(string path, JsonNode a, JsonNode b)
        {
            if (a is JsonObject x && b is JsonObject y)
            {
                foreach (var k in x.Select(p => p.Key).Union(y.Select(p => p.Key)).ToList())
                    if (!y.ContainsKey(k)) diffs.Add(path + "/" + k + ": " + Text(x[k]) + " → yok");
                    else if (x.ContainsKey(k)) Compare(path + "/" + k, x[k], y[k]);
                    else New(path + "/" + k, y[k]);
            }
            else if (a is JsonArray m && b is JsonArray n && n.Count >= m.Count)
                for (var i = 0; i < n.Count; i++) { if (i < m.Count) Compare(path + "[" + i + "]", m[i], n[i]); else New(path + "[" + i + "]", n[i]); }
            else if (!JsonNode.DeepEquals(a, b)) diffs.Add(path + ": " + Text(a) + " → " + Text(b));
        }

        void New(string path, JsonNode value)
        {
            var known = allowed.ContainsKey(path) && (allowed[path] is JsonObject o && o.ContainsKey("desen")
                ? Regex.IsMatch(Text(value), "^(?:" + (string)o["desen"] + ")$") : JsonNode.DeepEquals(allowed[path], value));
            if (known) added.Add(path); else diffs.Add(path + ": yok → " + Text(value));
        }

        static string Text(JsonNode n) => n == null ? "null" : n.ToJsonString();
    }
}
