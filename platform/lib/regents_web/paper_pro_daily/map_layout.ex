defmodule RegentsWeb.PaperProDaily.MapLayout do
  @moduledoc "Groups published papers by title and lays out a connected circular map."

  alias RegentsWeb.PaperProDaily.Reading

  # Order the topics around the circle so neighbouring clusters have a common subject.
  @topics [
    {"swarms", "Agent Teams",
     ~r/\b(?:\w*swarm\w*|multi[- ]agent|agent\s+teams?|coordination|delegation|collaboration|
       cooperati\w*|self[- ]organi[sz]\w*|collective|artifact[- ]exclusive|communication)\b/ixu},
    {"harnesses", "Harnesses",
     ~r/\b(?:\w*harness\w*|environments?|coding[- ]agents?|workspaces|agent\s+runtimes?|
       agent\s+assessment|long[- ]horizon|tool[- ]use|agent\s+system|gym)\b/ixu},
    {"learning", "Learning",
     ~r/\b(?:reinforcement\s+learning|distillation|post[- ]training|self[- ]supervision|
       test[- ]time|reward\s+models?|generali[sz]\w*|skill\s+acquisition|reasoning|
       self[- ]improv\w*|train(?:ing|ed)?|quality[- ]diversity|adaptation|heuristic)\b/ixu},
    {"science", "Science",
     ~r/\b(?:scien(?:ce|tific|tists?)|[a-z]*research(?:ers?)?|discover(?:y|ies)|autoresearch|
       molecular|molecule|protein|physics|nmr|wave\s+equation|weather|chemistry|
       papers?\s+writing|experiments?)\b/ixu},
    {"memory", "Memory",
     ~r/\b(?:memor(?:y|ies)|kv[- ]cache|forgetting|world\s+models?|context\s+observation|
       knowledge\s+graphs?|personalization|stateless|agentic\s+search|corpus|retrieval)\b/ixu},
    {"systems", "Systems",
     ~r/\b(?:rust|event[- ]sourced|inference|runtime|replay|serving|internet|
       system\s+design|integration|distribution|operating)\b/ixu},
    {"security", "Security",
     ~r/\b(?:formal\s+verification|cryptograph\w*|signature|encryption|quantum|audit|
       adversarial\s+attacks?|cheating|safety|insecure|stealth|malicious|self[- ]replicat\w*|
       interpretability|vulnerabilit\w*|provable|supply\s+chain|eth(?:ereum)?|eip[- ]?\d+)\b/ixu},
    {"markets", "Economics",
     ~r/\b(?:econom\w*|companies|commerce|markets?|trading|fiat|finance|marketing|mppx|
       strategic\s+economic|profit|adoption|recommendations?|recommender)\b/ixu}
  ]

  @hub_radius 246
  @label_radius 351
  @cluster_radius 79
  @golden_angle :math.pi() * (3 - :math.sqrt(5))

  @doc "The public topic keys accepted by the archive's search."
  def topic_keys, do: Enum.map(@topics, &elem(&1, 0))

  @doc "Returns graph coordinates in a square world centred on the origin."
  def build(papers) do
    grouped = Enum.group_by(papers, &topic(&1.title))

    {clusters, nodes, edges} =
      @topics
      |> Enum.with_index()
      |> Enum.reduce({[], [], []}, fn {{key, label, _}, index}, {clusters, nodes, edges} ->
        case Map.get(grouped, key) do
          nil ->
            {clusters, nodes, edges}

          items ->
            hub = hub(key, label, index, length(items))
            {points, links} = place(items, hub)
            {[hub | clusters], points ++ nodes, links ++ edges}
        end
      end)

    clusters = Enum.reverse(clusters)

    %{
      clusters: clusters,
      nodes: Enum.sort_by(nodes, &{Date.to_gregorian_days(&1.date), &1.id}, :desc),
      edges: bridges(nodes, clusters) ++ backbone(clusters) ++ edges
    }
  end

  defp topic(title) do
    {topic, score} = title_scores(title) |> Enum.max_by(&elem(&1, 1))
    if score == 0, do: "systems", else: topic
  end

  defp title_scores(title) do
    Enum.map(@topics, fn {key, _, pattern} -> {key, length(Regex.scan(pattern, title))} end)
  end

  defp hub(key, label, index, count) do
    angle = index * 2 * :math.pi() / length(@topics) - :math.pi() / 2
    {x, y} = polar(@hub_radius, angle)
    {label_x, label_y} = polar(@label_radius, angle)
    %{key: key, label: label, x: x, y: y, label_x: label_x, label_y: label_y, count: count}
  end

  # A sunflower spiral puts more space between points than concentric rows of fixed size.
  # Placing older papers first keeps their positions when papers are added to a sparse cluster.
  defp place(papers, hub) do
    spacing = min(19, @cluster_radius / :math.sqrt(hub.count))

    papers
    |> Enum.sort_by(&{Date.to_gregorian_days(&1.date), &1.id})
    |> Enum.with_index()
    |> Enum.reduce({[], []}, fn {paper, index}, {nodes, edges} ->
      {x, y} = polar(spacing * :math.sqrt(index + 1), index * @golden_angle)

      node = %{
        id: paper.id,
        title: paper.title,
        date: paper.date,
        byline: Reading.byline(paper),
        anchor: Reading.anchor(paper),
        topic: hub.key,
        x: hub.x + x,
        y: hub.y + y
      }

      # Every paper links to the hub or a previously connected paper in its topic.
      neighbor = Enum.min_by([hub | nodes], &distance_squared(&1, node))
      {[node | nodes], [edge(neighbor, node, "local", hub.key) | edges]}
    end)
  end

  defp backbone([]), do: []
  defp backbone([_]), do: []
  defp backbone([first, second]), do: [edge(first, second, "backbone", nil)]

  defp backbone([first | _] = clusters) do
    clusters
    |> Enum.zip(tl(clusters) ++ [first])
    |> Enum.map(fn {a, b} -> edge(a, b, "backbone", nil) end)
  end

  # A paper that matches another topic can bridge the clusters. One line per
  # topic pair keeps those overlaps legible without turning the map into a mesh.
  defp bridges(nodes, clusters) do
    hubs = Map.new(clusters, &{&1.key, &1})

    nodes
    |> Enum.flat_map(fn node ->
      for {topic, score} <- title_scores(node.title),
          topic != node.topic and score > 0,
          hub = hubs[topic],
          do: {Enum.sort([node.topic, topic]), -score, distance_squared(node, hub), node, hub}
    end)
    |> Enum.sort_by(fn {_pair, score, distance, node, hub} ->
      {score, distance, node.id, hub.key}
    end)
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.take(12)
    |> Enum.map(fn {_pair, _score, _distance, node, hub} ->
      edge(node, hub, "related", node.topic)
    end)
  end

  defp edge(a, b, kind, topic) do
    %{x1: a.x, y1: a.y, x2: b.x, y2: b.y, kind: kind, topic: topic}
  end

  defp distance_squared(a, b), do: (a.x - b.x) ** 2 + (a.y - b.y) ** 2

  defp polar(radius, angle) do
    {round(radius * :math.cos(angle)), round(radius * :math.sin(angle))}
  end
end
